import Foundation
import ImageIO
import SwiftUI
import CoreGraphics
import XKit

/// Memory-conscious image loading: downloads with a plain URLSession (no cookies),
/// decodes with ImageIO downsampling to the display size, caches decoded CGImages in
/// an NSCache with a byte budget, and keeps the downloaded bytes in a small LRU disk
/// cache so the next launch shows images instantly (and background refresh can warm it).
final class ImageLoader: @unchecked Sendable {
    static let shared = ImageLoader()

    /// URLs that will never decode (4xx / bad bytes). Remembered for the session so a
    /// dead row cannot re-download on every appearance, and prefetch skips them too.
    private let failedLock = NSLock()
    private var permanentFailures: Set<String> = []

    private func isPermanentFailure(_ url: URL) -> Bool {
        failedLock.withLock { permanentFailures.contains(url.absoluteString) }
    }

    private func markPermanentFailure(_ url: URL) {
        failedLock.withLock {
            if permanentFailures.count > 600 { permanentFailures.removeAll() }
            permanentFailures.insert(url.absoluteString)
        }
    }

    private let cache = NSCache<NSString, CGImageBox>()
    private let session: URLSession
    /// `Caches/perch-img` — downloaded bytes keyed by a hash of the URL (see `fileStem`).
    private let diskDir: URL?
    /// Serial queue for writes, deletes and trimming. `lastTrim` is only read/written on it.
    private let ioQueue = DispatchQueue(label: "com.perch.imageloader.disk", qos: .utility)
    /// Reads have their own queue: a picture the reader is waiting for must not stand in
    /// line behind the files being saved. (Writes are atomic, so a read never sees half.)
    private let readQueue = DispatchQueue(label: "com.perch.imageloader.read", qos: .userInitiated,
                                          attributes: .concurrent)
    private var lastTrim = Date.distantPast
    /// Downloads in flight, keyed like the memory cache.
    private let inflightLock = NSLock()
    private var inflight: [String: Flight] = [:]

    /// One running load and how many callers still want it (both guarded by `inflightLock`).
    private final class Flight {
        var task: Task<CGImage, Error>!
        var waiters = 1
        /// The network part, once it exists, so a row coming on screen can speed up a
        /// download that started as a preload.
        var transfer: URLSessionTask?
        var urgent: Bool
        /// The decoded picture goes to the memory cache (false: only the file is wanted).
        var keep: Bool
        init(urgent: Bool, keep: Bool) { self.urgent = urgent; self.keep = keep }
    }

    /// Pictures at most this big (profile pictures, tiny previews) always finish: they are
    /// a few KB and will be needed again. Bigger ones stop when nobody waits for them.
    private static let alwaysFinishPixels = 200

    final class CGImageBox {
        let image: CGImage
        init(_ i: CGImage) { image = i }
    }

    #if os(watchOS)
    private static let diskLimit = 60 * 1024 * 1024
    #else
    private static let diskLimit = 150 * 1024 * 1024
    #endif

    /// Background prefetch never runs more than three downloads at a time, across
    /// all `prefetch` / `prefetchFeed` calls.
    private static let prefetchGate = PrefetchGate(limit: 3)

    private init() {
        #if os(watchOS)
        cache.totalCostLimit = 24 * 1024 * 1024
        cache.countLimit = 150
        #else
        cache.totalCostLimit = 60 * 1024 * 1024
        cache.countLimit = 300
        #endif
        let cfg = URLSessionConfiguration.default
        cfg.httpShouldSetCookies = false
        cfg.httpCookieAcceptPolicy = .never
        // Bytes live in our own LRU disk cache; keep URLCache memory-only so the same
        // image is not stored twice.
        cfg.urlCache = URLCache(memoryCapacity: 2 * 1024 * 1024, diskCapacity: 0)
        cfg.requestCachePolicy = .returnCacheDataElseLoad
        cfg.timeoutIntervalForRequest = 20
        session = URLSession(configuration: cfg)

        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
        let dir = base?.appendingPathComponent("perch-img", isDirectory: true)
        if let dir {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        diskDir = dir
    }

    // MARK: - Loading

    func cached(_ url: URL, maxPixel: Int) -> CGImage? {
        cache.object(forKey: key(url, maxPixel))?.image
    }

    /// Returns the decoded image: memory cache, then disk cache, then the network
    /// (downloaded bytes are written to the disk cache before decoding).
    /// - Parameter urgent: the picture is on screen (preloads pass false and give way).
    /// - Parameter keep: hold the decoded picture in memory. False for pictures far down the
    ///   list: 24 MB is a few screens of photos, and they would push out the visible ones.
    func load(_ url: URL, maxPixel: Int, urgent: Bool = true, keep: Bool = true) async throws -> CGImage {
        let k = key(url, maxPixel)
        if let c = cache.object(forKey: k) { return c.image }
        // Saved (offline) media: decode straight from the local file.
        if url.isFileURL {
            guard let bytes = try? Data(contentsOf: url),
                  let image = Self.downsample(bytes, maxPixel: maxPixel) else {
                throw URLError(.fileDoesNotExist)
            }
            cache.setObject(CGImageBox(image), forKey: k, cost: image.bytesPerRow * image.height)
            return image
        }
        // One download per image: the visible row and the preloader (or two rows
        // showing the same avatar) share a single request.
        let name = k as String
        let flight: Flight = inflightLock.withLock {
            if let running = inflight[name] {
                running.waiters += 1
                if keep { running.keep = true }
                if urgent, !running.urgent {
                    running.urgent = true
                    running.transfer?.priority = URLSessionTask.highPriority
                }
                return running
            }
            let created = Flight(urgent: urgent, keep: keep)
            created.task = Task(priority: urgent ? .userInitiated : .utility) {
                defer { self.landed(created, name) }
                return try await self.fetchAndDecode(url, maxPixel: maxPixel, key: k, flight: created)
            }
            inflight[name] = created
            return created
        }
        return try await withTaskCancellationHandler {
            try await flight.task.value
        } onCancel: {
            self.abandon(flight, name, maxPixel: maxPixel)
        }
    }

    private func landed(_ flight: Flight, _ name: String) {
        inflightLock.withLock { if inflight[name] === flight { inflight[name] = nil } }
    }

    /// A row scrolled away before its picture arrived. When nobody else waits for it the
    /// download stops, so it no longer competes with the pictures on screen. Removed in
    /// the same step: a row that comes back starts a new load, never joins a dying one.
    private func abandon(_ flight: Flight, _ name: String, maxPixel: Int) {
        inflightLock.withLock {
            flight.waiters -= 1
            guard flight.waiters <= 0, maxPixel > Self.alwaysFinishPixels else { return }
            if inflight[name] === flight { inflight[name] = nil }
            flight.task.cancel()
        }
    }

    /// The bytes, at the priority the flight has (and may still be given later).
    private func download(_ url: URL, flight: Flight) async throws -> (Data, URLResponse) {
        #if DEBUG
        if url.host == ImageBench.host { return (try await ImageBench.fetch(url), URLResponse()) }
        #endif
        let observer = TransferObserver { [weak self] transfer in
            self?.inflightLock.withLock {
                flight.transfer = transfer
                transfer.priority = flight.urgent ? URLSessionTask.highPriority : URLSessionTask.lowPriority
            }
        }
        return try await session.data(for: URLRequest(url: url), delegate: observer)
    }

    private func fetchAndDecode(_ url: URL, maxPixel: Int, key k: NSString, flight: Flight) async throws -> CGImage {
        if isPermanentFailure(url) { throw URLError(.badServerResponse) }
        if let bytes = await diskData(for: url) {
            if let img = Self.downsample(bytes, maxPixel: maxPixel) {
                cache.setObject(CGImageBox(img), forKey: k, cost: img.bytesPerRow * img.height)
                return img
            }
            // A bad file (older builds stored error pages): drop it and download again.
            await removeFromDisk(url)
        }
        let startedAt = Date()
        let (downloaded, response) = try await download(url, flight: flight)
        // Images are most of the traffic: let the link-speed estimate see them.
        TransferMonitor.shared.record(bytes: downloaded.count, over: Date().timeIntervalSince(startedAt))
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            // 408 and 429 pass: such a photo stayed broken until Perch was started again.
            if (400..<500).contains(http.statusCode), http.statusCode != 408, http.statusCode != 429 {
                markPermanentFailure(url)
            }
            throw URLError(.badServerResponse)
        }
        guard let img = Self.downsample(downloaded, maxPixel: maxPixel) else {
            markPermanentFailure(url)
            throw URLError(.cannotDecodeContentData)
        }
        if inflightLock.withLock({ flight.keep }) {
            cache.setObject(CGImageBox(img), forKey: k, cost: img.bytesPerRow * img.height)
        }
        // Only bytes that really decode go to the disk cache; anything else would
        // fail forever. Not waited for: the picture is ready now.
        ioQueue.async { self.writeDisk(downloaded, for: url) }
        return img
    }

    /// Fire-and-forget, low priority warm-up used by background refresh: downloads the
    /// bytes into the disk cache and decodes them so the feed renders instantly when the
    /// app is opened. At most three downloads run at a time; URLs that are already in
    /// memory or on disk are skipped. Not `async`, so no caller has to await it; callers
    /// that want to spend their background budget on it can `await` the returned task.
    @discardableResult
    func prefetch(_ pictures: [Picture]) -> Task<Void, Never> { prefetchItems(pictures) }

    /// Warms the exact images a feed page is about to display. For work with a budget
    /// (background refresh); a list on screen uses `lookAhead`.
    @discardableResult
    func prefetchFeed(_ tweets: [XTweet], saved: Set<String> = []) -> Task<Void, Never> {
        prefetchItems(Self.pictures(of: Array(tweets.prefix(LinkBudget.prefetchPostCount)), saved: saved))
    }

    typealias Picture = (url: URL, maxPixel: Int)

    /// Every picture these posts show in a list, in reading order, with the decode size
    /// their rows ask for (the same cache key, or the row would still start grey).
    /// `saved`: posts whose pictures are in the Saved folder; their rows show those files.
    static func pictures(of tweets: [XTweet], saved: Set<String> = []) -> [Picture] {
        var items: [Picture] = []
        var seen = Set<String>()
        func add(_ url: URL?, _ maxPixel: Int) {
            guard let url, seen.insert("\(maxPixel)|\(url.absoluteString)").inserted else { return }
            items.append((url, maxPixel))
        }
        func addMedia(_ media: [XMedia], cappedAt height: CGFloat?) {
            if height == nil, media.count >= 2, media.allSatisfy({ $0.type == .photo }) {
                for m in media.prefix(4) { add(m.feedURL, gridPixels) }       // FeedPostView.gridTile
            } else if let first = media.first {
                let image = feedImage(for: first, cappedAt: height)
                add(image.url, image.maxPixel)
            }
        }
        for tweet in tweets {
            let t = tweet.displayed
            // `Avatar` shows the `_bigger` variant at feed size (44 pt).
            add(t.author.avatarLargeURL ?? t.author.avatarURL, avatarPixels)
            // Only what the lists will really show (Settings > Display > Photos).
            switch PerchSettings.photoStyle {
            case .large: if !saved.contains(t.id) { addMedia(t.media, cappedAt: nil) }
            case .small: if !saved.contains(t.id) { addMedia(t.media, cappedAt: PhotoStyle.smallHeight) }
            case .hidden: continue
            }
            // A quoted post shows one capped thumbnail and no profile picture.
            if let quoted = t.quotedTweet?.value { addMedia(quoted.media, cappedAt: quotedMediaHeight) }
        }
        return items
    }

    /// Decode size of one tile of a photo grid.
    static let gridPixels = 300
    /// Height cap of the thumbnail inside a quoted post, and in a notification.
    static let quotedMediaHeight: CGFloat = 80
    static let notificationMediaHeight: CGFloat = 90
    /// Decode size of the profile picture in a post (44 pt).
    static let avatarPixels = Int(44 * 2.5)

    /// The reader is at some row of a list: have the pictures of the rows around it
    /// decoded, and the files of the ones further down on disk. Called for every row that
    /// appears; the newest call replaces what earlier ones were still waiting to load.
    func lookAhead(near: [Picture], far: [Picture]) {
        Task(priority: .utility) { await Self.lookahead.want(near, then: far) }
    }

    /// The same for list rows: posts, conversations and people.
    static func pictures(of items: [TimelineItem], saved: Set<String> = []) -> [Picture] {
        items.flatMap { item -> [Picture] in
            if case .user(let u) = item {
                return (u.avatarLargeURL ?? u.avatarURL).map { [($0, avatarPixels)] } ?? []
            }
            return pictures(of: item.tweets, saved: saved)
        }
    }

    /// The pictures of notification rows: up to three small profile pictures, one thumbnail.
    static func pictures(of notifications: [XNotification]) -> [Picture] {
        notifications.flatMap { n -> [Picture] in
            var out: [Picture] = n.users.prefix(3).compactMap { u in u.avatarURL.map { ($0, Int(24 * 2.5)) } }
            if PerchSettings.photoStyle != .hidden, let first = n.tweet?.media.first {
                out.append(feedImage(for: first, cappedAt: notificationMediaHeight))
            }
            return out
        }
    }

    private static let lookahead = Lookahead()

    /// What the lookahead still has to do for one picture.
    fileprivate func isDecoded(_ p: Picture) -> Bool { cache.object(forKey: key(p.url, p.maxPixel)) != nil }
    fileprivate func isOnDisk(_ p: Picture) -> Bool { hasDiskData(for: p.url) }
    fileprivate func isHopeless(_ p: Picture) -> Bool { isPermanentFailure(p.url) }

    /// The URL and decode size the feed uses for one media item. Aspect ratios below
    /// 0.9 (screenshots) use the 1200 px "medium" image decoded tall enough to stay
    /// sharp at full width; everything else uses the 680 px "small" one at 450 px.
    static func feedImage(for media: XMedia, cappedAt height: CGFloat?) -> (url: URL, maxPixel: Int) {
        let base = feedImage(for: media)
        // A capped thumbnail (quote, notification: 80–90 pt tall) decodes smaller: the feed
        // size of a tall screenshot is megabytes of the memory cache.
        guard let height else { return base }
        // X's 680 px file is plenty, also for a tall screenshot. The cap is a height and
        // `maxPixel` the long side: a wide picture was decoded too small, and looked soft.
        let long = height * 2.5 * max(1, CGFloat(media.aspectRatio))
        return (media.feedURL, min(base.maxPixel, max(200, Int(long))))
    }

    static func feedImage(for media: XMedia) -> (url: URL, maxPixel: Int) {
        let ratio = media.aspectRatio
        if ratio < 0.9 {
            return (media.fullURL, min(1400, Int(450 / max(ratio, 0.3))))
        }
        return (media.feedURL, 450)
    }

    @discardableResult
    private func prefetchItems(_ items: [(url: URL, maxPixel: Int)]) -> Task<Void, Never> {
        Task.detached(priority: .utility) { [self] in
            await withTaskGroup(of: Void.self) { group in
                for item in items {
                    group.addTask { [self] in
                        if Task.isCancelled { return }
                        if self.cache.object(forKey: self.key(item.url, item.maxPixel)) != nil { return }
                        if self.hasDiskData(for: item.url) { return }
                        await Self.prefetchGate.acquire()
                        if Task.isCancelled {
                            await Self.prefetchGate.release()
                            return
                        }
                        _ = try? await self.load(item.url, maxPixel: item.maxPixel, urgent: false)
                        await Self.prefetchGate.release()
                    }
                }
            }
        }
    }

    #if !os(watchOS)
    /// "Clear image cache" in the iPhone's settings.
    func purge() { cache.removeAllObjects() }
    #endif

    private func key(_ url: URL, _ px: Int) -> NSString { "\(px)|\(url.absoluteString)" as NSString }

    /// Cheap synchronous check used by prefetch to avoid downloading bytes that are
    /// already cached. Callable from any thread (the disk folder is immutable).
    private func hasDiskData(for url: URL) -> Bool {
        guard let file = diskFile(for: url) else { return false }
        return FileManager.default.fileExists(atPath: file.path)
    }

    // MARK: - Disk cache (Caches/perch-img, LRU by modification date)

    private func diskFile(for url: URL) -> URL? {
        guard let diskDir else { return nil }
        return diskDir.appendingPathComponent(Self.fileStem(url)).appendingPathExtension("img")
    }

    /// FNV-1a 64 of the URL string: short, stable, filesystem-safe file name.
    private static func fileStem(_ url: URL) -> String {
        var hash: UInt64 = 14695981039346656037
        for byte in url.absoluteString.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return String(hash, radix: 16)
    }

    private func diskData(for url: URL) async -> Data? {
        await withCheckedContinuation { (cont: CheckedContinuation<Data?, Never>) in
            readQueue.async { cont.resume(returning: self.readDisk(url)) }
        }
    }

    private func removeFromDisk(_ url: URL) async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            ioQueue.async {
                if let file = self.diskFile(for: url) { try? FileManager.default.removeItem(at: file) }
                cont.resume()
            }
        }
    }

    /// Runs on `readQueue`.
    private func readDisk(_ url: URL) -> Data? {
        guard let file = diskFile(for: url) else { return nil }
        guard let data = try? Data(contentsOf: file) else { return nil }
        // LRU: bump the modification date on every hit.
        ioQueue.async {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: file.path)
        }
        return data
    }

    /// Runs on `ioQueue`.
    private func writeDisk(_ data: Data, for url: URL) {
        guard !data.isEmpty, let file = diskFile(for: url) else { return }
        try? data.write(to: file, options: .atomic)
        trimDiskIfNeeded()
    }

    /// Runs on `ioQueue`. Throttled eviction: when the folder grows past the budget,
    /// delete the oldest files down to 75 % of it.
    private func trimDiskIfNeeded() {
        let now = Date()
        guard now.timeIntervalSince(lastTrim) > 30 else { return }
        lastTrim = now
        guard let diskDir else { return }
        guard let files = try? FileManager.default.contentsOfDirectory(
            at: diskDir,
            includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        var entries: [(url: URL, date: Date, size: Int)] = []
        var total = 0
        for file in files {
            let values = try? file.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let size = values?.fileSize ?? 0
            total += size
            entries.append((url: file, date: values?.contentModificationDate ?? Date.distantPast, size: size))
        }
        guard total > Self.diskLimit else { return }
        entries.sort { $0.date < $1.date }
        var remaining = total
        for entry in entries {
            if remaining <= Self.diskLimit * 3 / 4 { break }
            try? FileManager.default.removeItem(at: entry.url)
            remaining -= entry.size
        }
    }

    // MARK: - Decoding

    static func downsample(_ data: Data, maxPixel: Int) -> CGImage? {
        let srcOpts = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let src = CGImageSourceCreateWithData(data as CFData, srcOpts) else { return nil }
        let opts = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ] as CFDictionary
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts)
    }
}

/// Keeps the pictures around the reader ready. Holds one list of wishes, nearest first: a
/// new position replaces it, so a fast scroll never leaves a queue of pictures nobody will
/// look at. At most three run at once, at low priority; what is already running finishes
/// (it was the nearest a moment ago).
private actor Lookahead {
    private var near: [ImageLoader.Picture] = []
    private var far: [ImageLoader.Picture] = []
    private var running = 0
    private static let limit = 3

    func want(_ near: [ImageLoader.Picture], then far: [ImageLoader.Picture]) {
        // Two posts by one author are one picture: a duplicate would take a second slot.
        var seen = Set<String>()
        func unique(_ list: [ImageLoader.Picture]) -> [ImageLoader.Picture] {
            list.filter { seen.insert("\($0.maxPixel)|\($0.url.absoluteString)").inserted }
        }
        self.near = unique(near)
        self.far = unique(far)
        pump()
    }

    private func next() -> (picture: ImageLoader.Picture, keep: Bool)? {
        let loader = ImageLoader.shared
        while !near.isEmpty {
            let p = near.removeFirst()
            if !loader.isDecoded(p), !loader.isHopeless(p) { return (p, true) }
        }
        while !far.isEmpty {
            let p = far.removeFirst()
            // On disk is enough this far away: decoding it now would push the pictures on
            // screen out of the memory cache.
            if !loader.isDecoded(p), !loader.isOnDisk(p), !loader.isHopeless(p) { return (p, false) }
        }
        return nil
    }

    private func pump() {
        while running < Self.limit, let (p, keep) = next() {
            running += 1
            Task(priority: .utility) {
                _ = try? await ImageLoader.shared.load(p.url, maxPixel: p.maxPixel, urgent: false, keep: keep)
                self.finished()
            }
        }
    }

    private func finished() {
        running -= 1
        pump()
    }
}

/// Hands over a data task as soon as URLSession creates it (to set its priority).
private final class TransferObserver: NSObject, URLSessionTaskDelegate {
    private let onCreate: (URLSessionTask) -> Void
    init(onCreate: @escaping (URLSessionTask) -> Void) { self.onCreate = onCreate }
    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) { onCreate(task) }
}

/// Caps concurrent background downloads. Requests that arrive while the slots are
/// full park on a continuation and are resumed in FIFO order.
private actor PrefetchGate {
    private let limit: Int
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(limit: Int) {
        self.limit = limit
    }

    func acquire() async {
        if active < limit {
            active += 1
            return
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            waiters.append(continuation)
        }
    }

    func release() {
        if waiters.isEmpty {
            active = max(0, active - 1)
        } else {
            // Hand this slot straight to the next waiter; `active` stays unchanged.
            let next = waiters.removeFirst()
            next.resume()
        }
    }
}

/// `AsyncImage` replacement backed by `ImageLoader`. `placeholderURL` (X's tiny preview)
/// is shown, blurred, until `url` has finished loading. The memory cache is read
/// synchronously in `init`, so an already-decoded image is on screen in the first frame.
struct RemoteImage: View {
    let url: URL?
    var placeholderURL: URL? = nil
    var maxPixel: Int = 300
    var contentMode: ContentMode = .fill
    /// Lower-quality copy of the same picture, already decoded from the feed cache.
    /// Shown in the first frame and kept until the full image arrives.
    var fallbackURL: URL? = nil
    var fallbackMaxPixel: Int = 300
    /// Told when the image could not be loaded (and when a new attempt starts).
    var onFailure: ((Bool) -> Void)? = nil

    @State private var image: CGImage?
    @State private var placeholder: CGImage?
    @State private var failed = false

    private static let placeholderPixels = 200
    /// A tall photo's feed copy and full copy are one file decoded at two sizes.
    private struct LoadKey: Hashable { let url: URL?; let maxPixel: Int }

    init(url: URL?, placeholderURL: URL? = nil, maxPixel: Int = 300, contentMode: ContentMode = .fill,
         fallbackURL: URL? = nil, fallbackMaxPixel: Int = 300, onFailure: ((Bool) -> Void)? = nil) {
        self.onFailure = onFailure
        self.url = url
        self.placeholderURL = placeholderURL
        self.maxPixel = maxPixel
        self.contentMode = contentMode
        self.fallbackURL = fallbackURL
        self.fallbackMaxPixel = fallbackMaxPixel
        _image = State(initialValue: Self.cached(url, maxPixel) ?? Self.cached(fallbackURL, fallbackMaxPixel))
        _placeholder = State(initialValue: placeholderURL.flatMap {
            ImageLoader.shared.cached($0, maxPixel: RemoteImage.placeholderPixels)
        })
    }

    private static func cached(_ url: URL?, _ maxPixel: Int) -> CGImage? {
        guard let url else { return nil }
        return ImageLoader.shared.cached(url, maxPixel: maxPixel)
    }

    var body: some View {
        ZStack {
            if let image {
                picture(image)
            } else if let placeholder {
                picture(placeholder)
                    .opacity(0.65)
            } else {
                Skeleton(corner: 0, isStill: failed || url == nil)
                    .overlay {
                        if failed { Image(systemName: "photo").foregroundStyle(.secondary) }
                    }
            }
        }
        .clipped()
        .task(id: LoadKey(url: url, maxPixel: maxPixel)) { await loadFull() }
        .onChange(of: failed) { _, value in onFailure?(value) }
        .task(id: placeholderURL) { await loadPlaceholder() }
    }

    private func picture(_ cg: CGImage) -> some View {
        Image(decorative: cg, scale: 1)
            .resizable()
            .aspectRatio(contentMode: contentMode)
    }

    private func loadFull() async {
        failed = false
        guard let url else {
            image = nil
            return
        }
        #if DEBUG
        let appearedAt = Date()
        let readyAtOnce = image != nil || ImageLoader.shared.cached(url, maxPixel: maxPixel) != nil
        ImageBench.appeared(url, ready: readyAtOnce)
        defer {
            if !readyAtOnce {
                if image != nil { ImageBench.arrived(url, after: Date().timeIntervalSince(appearedAt)) } else { ImageBench.left(url) }
            }
        }
        #endif
        // The view starts with a cached image (see `init`: the full one, or the
        // feed-sized fallback); never blank it, only replace it when the full
        // image has arrived.
        if let c = ImageLoader.shared.cached(url, maxPixel: maxPixel) {
            image = c
            return
        }
        if image == nil, let fallbackURL {
            image = ImageLoader.shared.cached(fallbackURL, maxPixel: fallbackMaxPixel)
        }
        // The task only restarts for another picture or size, so a download that failed once
        // used to stay broken for as long as the row stayed on screen: retry, backing off.
        for attempt in 0..<3 {
            do {
                let loaded = try await ImageLoader.shared.load(url, maxPixel: maxPixel)
                // Replaced meanwhile by a newer request, which may have finished first.
                if !Task.isCancelled { image = loaded }
                return
            } catch {
                if error is CancellationError || Task.isCancelled { return }
                // A 4xx or undecodable body will not get better: no retries (the loader
                // remembers it too). Only a flaky link is worth three attempts.
                if let u = error as? URLError,
                   // `.cancelled`: the shared download was given up just as this row joined it.
                   ![.cancelled, .timedOut, .networkConnectionLost, .notConnectedToInternet,
                     .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed].contains(u.code) {
                    failed = image == nil       // the feed's copy is on screen: not a failure to show
                    return
                }
                if attempt == 2 { failed = image == nil; return }
                try? await Task.sleep(nanoseconds: 700_000_000 << UInt64(attempt))
                if Task.isCancelled { return }
            }
        }
    }

    private func loadPlaceholder() async {
        guard let placeholderURL else {
            placeholder = nil
            return
        }
        if let c = ImageLoader.shared.cached(placeholderURL, maxPixel: Self.placeholderPixels) {
            placeholder = c
            return
        }
        // The picture itself is often here within a moment (preloaded, or on disk): only
        // spend a second download on the preview when it is not.
        try? await Task.sleep(for: .milliseconds(150))
        guard !Task.isCancelled, image == nil else { return }
        let loaded = try? await ImageLoader.shared.load(placeholderURL, maxPixel: Self.placeholderPixels)
        if !Task.isCancelled { placeholder = loaded }
    }
}

struct Avatar: View {
    let user: XUser
    var size: CGFloat = 24

    var body: some View {
        // Any other size starts from the feed's copy when that is in memory: opening a
        // profile from a post showed a grey disc first, for a picture already on screen.
        RemoteImage(url: size > 40 ? user.avatarLargeURL : user.avatarURL, maxPixel: Int(size * 2.5),
                    fallbackURL: user.avatarLargeURL, fallbackMaxPixel: ImageLoader.avatarPixels)
            .frame(width: size, height: size)
            .clipShape(Circle())
            .accessibilityHidden(true)
    }
}
