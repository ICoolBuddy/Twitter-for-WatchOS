import SwiftUI

/// What happened to a video's sound, to explain a pause afterwards (Settings → Playback log).
/// Stays on the Watch; no titles, names or addresses in it.
@MainActor
enum PlaybackLog {
    private static let key = "playbackLog"
    private static let capacity = 120
    private static let next = "next video: "
    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "HH:mm:ss.S"
        return f
    }()

    static var lines: [String] { UserDefaults.standard.stringArray(forKey: key) ?? [] }

    /// Written at once: the app can be suspended or closed right after.
    static func add(_ text: String) {
        var all = lines
        // A playlist of short videos would push out everything that explains a pause: of several
        // switches in a row only the last one is kept.
        if text.hasPrefix(next), !text.hasPrefix(next + "paused"), let last = all.last,
           last.contains(" " + next), !last.contains(" " + next + "paused") { all.removeLast() }
        all.append(clock.string(from: Date()) + " " + text)
        UserDefaults.standard.set(Array(all.suffix(capacity)), forKey: key)
    }

    static func clear() { UserDefaults.standard.removeObject(forKey: key) }
}

struct PlaybackLogView: View {
    @State private var lines: [String] = []

    var body: some View {
        List {
            if lines.isEmpty {
                Text("Nothing yet").foregroundStyle(.secondary)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                Text(line).font(.caption2.monospaced())
            }
            if !lines.isEmpty {
                Button("Clear") {
                    PlaybackLog.clear()
                    lines = []
                }
            }
        }
        .screenTitle("Playback log")
        .onAppear { lines = PlaybackLog.lines.reversed() }
    }
}
