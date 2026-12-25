import Foundation
import XKit

/// Goes on with saved videos while the wrist is down. Perch itself loads 1 MB after the other
/// (`SavedStore.downloadVideo`), which stops when watchOS suspends it. On the way out the rest is handed
/// to the system in pieces, which it loads whenever it sees fit. Perch puts the finished ones into the
/// video and loads what is still missing, so a slow or refused background download costs nothing.
@MainActor
final class SavedBackground: NSObject, URLSessionDownloadDelegate {
    static let shared = SavedBackground()
    nonisolated private static let sessionID = "perch.watch.saved-videos"
    /// Small enough that little is lost with a broken one, at most forty of them.
    nonisolated private static let pieceBytes: Int64 = 16 * 1024 * 1024
    nonisolated private static let mostPieces: Int64 = 40

    struct Job {
        let post: String
        let video: String
        let url: URL
        /// What Perch has loaded itself.
        let done: Int64
        let total: Int64
    }

    nonisolated static let folder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("PerchPartial", isDirectory: true)
    }()

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        c.isDiscretionary = false
        c.sessionSendsLaunchEvents = true
        // The files are public: nothing of the login goes along.
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    /// Not on screen with the wrist up. Also right after a start in the background.
    private(set) static var isAway = true
    static func appIsActive(_ active: Bool) { isAway = !active }

    // MARK: Leaving

    private var handingOver = false

    /// Perch is about to be suspended. Asks the system for the time this needs.
    func handOver(_ jobs: [Job]) {
        guard !jobs.isEmpty, !handingOver else { return }
        handingOver = true
        let finished = DispatchSemaphore(value: 0)
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Saved videos go on") { expired in
            // Called a second time, on another thread, when the time is up early.
            if expired { finished.signal() } else { _ = finished.wait(timeout: .now() + 10) }
        }
        Task {
            defer { handingOver = false; finished.signal() }
            var have = Self.pieces() + (await running()).map(\.piece)
            for job in jobs {
                let size = max(Self.pieceBytes, (job.total - job.done) / Self.mostPieces + 1)
                let new = VideoPiece.missing(of: job.video, from: job.done, total: job.total, have: have, size: size)
                // Only a look at the clock: the wrist is up again.
                guard Self.isAway else { return }
                for piece in new {
                    var request = URLRequest(url: job.url)
                    request.setValue("bytes=\(piece.offset)-\(piece.end - 1)", forHTTPHeaderField: "Range")
                    let task = session.downloadTask(with: request)
                    task.taskDescription = job.post + "|" + piece.fileName
                    task.countOfBytesClientExpectsToReceive = piece.length
                    task.resume()
                }
                have += new
                if !new.isEmpty { Self.note("\(job.video): \(new.count) pieces handed over at \(job.done) of \(job.total)") }
            }
        }
    }

    // MARK: Coming back

    private struct Running {
        let task: URLSessionTask
        let post: String
        let piece: VideoPiece
    }

    private func running() async -> [Running] {
        await session.allTasks.compactMap { task in
            guard task.state == .running || task.state == .suspended,
                  let parts = task.taskDescription?.split(separator: "|", maxSplits: 1).map(String.init), parts.count == 2,
                  let piece = VideoPiece(fileName: parts[1]) else { return nil }
            return Running(task: task, post: parts[0], piece: piece)
        }
    }

    /// The pieces that have arrived.
    nonisolated static func pieces() -> [VideoPiece] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).compactMap { VideoPiece(fileName: $0) }
    }

    /// All of the video is here: Perch only has to put it together.
    nonisolated static func isComplete(_ video: String, done: Int64, total: Int64) -> Bool {
        VideoPiece.reach(of: video, from: done, total: total, have: pieces()) >= total
    }

    /// The piece that goes on at `place`, if it has arrived.
    nonisolated static func piece(of video: String, at place: Int64, total: Int64) -> VideoPiece? {
        pieces().filter { $0.video == video && $0.total == total && $0.covers(place) }.max { $0.end < $1.end }
    }

    /// Per video: how far its piece was, and since when.
    private var watched: [String: (piece: VideoPiece, received: Int64, since: Date)] = [:]

    /// Bytes the system has loaded of the piece at `place`; nil when Perch should load on by itself. A
    /// piece that has not begun, or stands still, is taken from the system while Perch is on screen.
    func progress(of video: String, at place: Int64, total: Int64) async -> Int64? {
        let all = await running().filter { $0.piece.video == video }
        for old in all where old.piece.total != total || old.piece.end <= place { old.task.cancel() }
        guard let now = all.first(where: { $0.piece.total == total && $0.piece.covers(place) }) else { return nil }
        let received = now.task.countOfBytesReceived
        if watched[video]?.piece != now.piece || watched[video]?.received != received {
            watched[video] = (now.piece, received, Date())
        }
        let stands = watched[video].map { Date().timeIntervalSince($0.since) > 15 } ?? false
        if received > 0, !stands { return received }
        if !Self.isAway { now.task.cancel() }
        return nil
    }

    /// The post is not wanted any more.
    func cancel(post: String, videos: [String]) {
        for piece in Self.pieces() where videos.contains(piece.video) { Self.remove(piece) }
        for video in videos { watched[video] = nil }
        Task { for r in await running() where r.post == post { r.task.cancel() } }
    }

    nonisolated static func remove(_ piece: VideoPiece) {
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(piece.fileName))
    }

    // MARK: Woken by the system

    /// When the system last said that it has told everything. A time, not a yes: one left over from an
    /// earlier round would end the next wait before its pieces are here.
    private var eventsEnded: Date?
    private var haveEventsEnded: Bool { eventsEnded.map { Date().timeIntervalSince($0) < 10 } ?? false }

    /// watchOS started Perch because pieces are done. The session has to exist to hear of them.
    func wake() async {
        _ = session
        // The end may have been told before this ran.
        for _ in 0..<40 where !haveEventsEnded { try? await Task.sleep(nanoseconds: 200_000_000) }
        eventsEnded = nil
        await SavedStore.shared.finishArrived()
    }

    nonisolated func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in self.eventsEnded = Date() }
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        guard let name = downloadTask.taskDescription?.split(separator: "|", maxSplits: 1).last.map({ String($0) }),
              let piece = VideoPiece(fileName: name) else { return }
        let http = downloadTask.response as? HTTPURLResponse
        let size = ((try? FileManager.default.attributesOfItem(atPath: location.path))?[.size] as? NSNumber)?.int64Value ?? 0
        // After a broken link the system may ask without our range (Apple, forum thread 47460). The file
        // then has another length and is of no use.
        guard http?.statusCode == 206, size == piece.length,
              let range = ContentRange(http?.value(forHTTPHeaderField: "Content-Range")),
              range.start == piece.offset, range.count == piece.length, range.total == piece.total else {
            Self.note("piece refused: status \(http?.statusCode ?? 0), \(size) of \(piece.length) bytes")
            return
        }
        // Now: the system deletes the file when this returns.
        try? FileManager.default.createDirectory(at: Self.folder, withIntermediateDirectories: true)
        let target = Self.folder.appendingPathComponent(piece.fileName)
        try? FileManager.default.removeItem(at: target)
        do {
            try FileManager.default.moveItem(at: location, to: target)
            Self.note("piece at \(piece.offset) of \(piece.total) arrived")
        } catch {
            Self.note("piece not kept: \(error.localizedDescription)")
        }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error, (error as? URLError)?.code != .cancelled else { return }
        Self.note("piece failed: \(error.localizedDescription)")
    }

    nonisolated private static func note(_ text: String) {
        Task { await RequestLog.shared.record(method: "-", url: nil, status: nil, durationMs: 0, note: "background: " + text) }
    }
}
