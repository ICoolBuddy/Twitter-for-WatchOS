import Foundation
import XKit

/// Loads X's best file of each saved video straight to the iPhone. Wi-Fi only: a few minutes
/// can be hundreds of megabytes. The system goes on with it while the app is closed.
@MainActor
final class SharperVideos: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = SharperVideos()
    nonisolated static let sessionID = "perch.sharper-videos"

    /// The names of the files on their way.
    @Published private(set) var loading: Set<String> = []
    /// X no longer has it: not asked for again until the next launch.
    private var gone: Set<String> = []
    /// One call after the other, or two would start the same download twice.
    private var last: Task<Void, Never>?

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        c.allowsCellularAccess = false
        c.allowsExpensiveNetworkAccess = false
        c.allowsConstrainedNetworkAccess = false
        // The files are public: nothing of the login goes along.
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    /// Everything that is wanted: starts what is new, stops what is not wanted any more.
    func load(_ wanted: [SavedPost.SharperVideo]) {
        let before = last
        last = Task {
            await before?.value
            let names = Set(wanted.map(\.name))
            var running: Set<String> = []
            for task in await session.allTasks {
                if let name = task.taskDescription, names.contains(name) { running.insert(name) } else { task.cancel() }
            }
            for video in wanted where !running.contains(video.name) && !gone.contains(video.name) {
                let task = session.downloadTask(with: video.url)
                task.taskDescription = video.name
                task.resume()
                running.insert(video.name)
            }
            if loading != running { loading = running }
        }
    }

    /// Started by the system because a download is done: the session has to exist to hear of it.
    func wake() async {
        _ = session
        try? await Task.sleep(nanoseconds: 2_000_000_000)
    }

    nonisolated func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                                didFinishDownloadingTo location: URL) {
        guard let name = downloadTask.taskDescription else { return }
        let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 || status == 206 else {
            if [403, 404, 410].contains(status) { Task { @MainActor in self.gone.insert(name) } }
            return
        }
        // The system deletes it when this returns.
        guard let own = SavedCopyStore.takeOver(location) else { return }
        Task { @MainActor in SavedCopyStore.shared.sharperArrived(own, name: name) }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let name = task.taskDescription else { return }
        Task { @MainActor in self.loading.remove(name) }
    }
}
