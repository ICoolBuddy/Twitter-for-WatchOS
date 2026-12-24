import Foundation
import UIKit
import XKit

/// Loads the pictures and videos of the saved posts from X, straight to the iPhone. Videos on
/// Wi-Fi only: a few minutes can be hundreds of megabytes. The system goes on with it while
/// the app is closed.
@MainActor
final class SavedDownloads: NSObject, ObservableObject, URLSessionDownloadDelegate {
    static let shared = SavedDownloads()
    nonisolated static let sessionID = "perch.saved-downloads"

    /// The names of the files on their way.
    @Published private(set) var loading: Set<String> = []
    /// X no longer has these: asked of the Watch, and not of X again until the next launch.
    @Published private(set) var gone: Set<String> = []
    /// Started while the app was open. The others the system may put off for hours.
    private var prompt: Set<Int> = []
    /// One call after the other, or two would start the same download twice.
    private var last: Task<Void, Never>?

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.background(withIdentifier: Self.sessionID)
        // The files are public: nothing of the login goes along.
        c.httpCookieStorage = nil
        c.httpShouldSetCookies = false
        c.urlCache = nil
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    /// Everything that is wanted: starts what is new, stops what is not wanted any more.
    func load(_ wanted: [SavedPost.Attachment]) {
        let before = last
        last = Task {
            await before?.value
            let names = Set(wanted.map(\.name))
            let open = UIApplication.shared.applicationState == .active
            var running: Set<String> = []
            for task in await session.allTasks {
                guard let name = task.taskDescription, names.contains(name), !running.contains(name) else {
                    task.cancel()
                    continue
                }
                // Asked for in the background and not begun: now that the app is open, at once.
                if open, task.countOfBytesReceived == 0, !prompt.contains(task.taskIdentifier) {
                    task.cancel()
                } else {
                    running.insert(name)
                }
            }
            for item in wanted where !running.contains(item.name) && !gone.contains(item.name) {
                // It may have arrived while this waited.
                guard !SavedCopyStore.shared.has(item.name) else { continue }
                guard let url = item.url else { continue }
                var request = URLRequest(url: url)
                if item.kind == .video {
                    request.allowsCellularAccess = false
                    request.allowsExpensiveNetworkAccess = false
                    request.allowsConstrainedNetworkAccess = false
                }
                let task: URLSessionDownloadTask
                if let rest = Self.takeRest(of: item.name) {
                    task = session.downloadTask(withResumeData: rest)
                } else {
                    task = session.downloadTask(with: request)
                }
                if open { prompt.insert(task.taskIdentifier) }
                task.taskDescription = item.name
                task.resume()
                running.insert(item.name)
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
            if [403, 404, 410].contains(status) {
                Task { @MainActor in
                    self.gone.insert(name)
                    SavedCopyStore.shared.askForMissing()       // the Watch may still have it
                }
            }
            return
        }
        // The system deletes it when this returns.
        guard let own = SavedCopyStore.takeOver(location) else { return }
        Task { @MainActor in SavedCopyStore.shared.downloaded(own, name: name) }
    }

    nonisolated func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let name = task.taskDescription else { return }
        // A long video that broke off goes on from there the next time.
        if let rest = (error as NSError?)?.userInfo[NSURLSessionDownloadTaskResumeData] as? Data {
            try? rest.write(to: Self.restFile(name), options: .atomic)
        }
        Task { @MainActor in self.loading.remove(name) }
    }

    nonisolated private static func restFile(_ name: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("rest-" + name)
    }

    /// Used once: if it is of no use any more, the next try starts from the beginning.
    private static func takeRest(of name: String) -> Data? {
        let file = restFile(name)
        defer { try? FileManager.default.removeItem(at: file) }
        return try? Data(contentsOf: file)
    }
}
