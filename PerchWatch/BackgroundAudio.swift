import AVFoundation
import WatchKit

/// The long-form audio session that lets a video go on outside the app. One for all videos:
/// each viewer holds it, and it is released a little after the last one lets go, so the next
/// video does not have to win the headphones again.
///
/// Never look at the route before asking. Headphones that are connected to the iPhone are not
/// in the Watch's route until an app activates: the Watch then borrows them (WWDC19, 716).
@MainActor
enum BackgroundAudio {
    private enum Phase { case off, asking, on }
    private static var phase = Phase.off
    private static var holders: Set<UUID> = []
    private static var waiting: [@MainActor (Bool) -> Void] = []
    /// A video plays meanwhile, without the session (`playMeanwhile`).
    private static var gaveWay = false
    /// Which request an answer belongs to.
    private static var round = 0
    private(set) static var askedAt = Date.distantPast
    private static var releasing: Task<Void, Never>?
    private static var observers: [NSObjectProtocol] = []
    private static var headphones = false
    private static var lookedAt = Date.distantPast

    static var isWanted: Bool { UserDefaults.standard.bool(forKey: PerchSettings.backgroundVideo) }

    /// The session is active and plays through headphones or a Bluetooth speaker. Through the
    /// Watch's own speaker a video stops with the app.
    static var isReady: Bool { phase == .on && hasHeadphones() }

    /// Looked up at most once a second: the video page asks four times a second.
    static func hasHeadphones(fresh: Bool = false) -> Bool {
        if fresh || Date().timeIntervalSince(lookedAt) > 1 {
            let bluetooth: Set<AVAudioSession.Port> = [.bluetoothA2DP, .bluetoothLE, .bluetoothHFP]
            headphones = AVAudioSession.sharedInstance().currentRoute.outputs.contains { bluetooth.contains($0.portType) }
            lookedAt = Date()
        }
        return headphones
    }

    /// For the playback log: port types only, never the headphones' name.
    static var route: String {
        let ports = AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType.rawValue }
        return ports.isEmpty ? "none" : ports.joined(separator: "+")
    }

    /// `then(true)` once the session is active, `then(false)` when it is switched off in the
    /// settings or could not start: the video then plays in the foreground only.
    static func hold(_ holder: UUID, then: @escaping @MainActor (Bool) -> Void) {
        holders.insert(holder)
        releasing?.cancel()
        releasing = nil
        observe()
        guard isWanted else {
            then(false)
            return
        }
        if phase == .on, hasHeadphones(fresh: true) {
            PlaybackLog.add("session kept, \(route)")
            then(true)
            return
        }
        waiting.append(then)
        if phase == .asking, Date().timeIntervalSince(askedAt) < 20 { return }
        ask()
    }

    private static func ask() {
        PlaybackLog.add("ask, route \(route)")
        let session = AVAudioSession.sharedInstance()
        round += 1
        let this = round
        phase = .asking
        gaveWay = false
        askedAt = Date()
        do {
            try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        } catch {
            answered(this, ok: false, code: (error as NSError).code)
            return
        }
        session.activate(options: []) { ok, error in
            let code = (error as NSError?)?.code ?? 0
            Task { @MainActor in answered(this, ok: ok, code: code) }
        }
    }

    private static func answered(_ this: Int, ok: Bool, code: Int) {
        let took = Int(Date().timeIntervalSince(askedAt) * 1000)
        PlaybackLog.add("answer \(ok ? "yes" : "no \(code)") \(took) ms, \(route)\(gaveWay ? ", late" : "")\(this == round ? "" : ", old")")
        guard this == round else { return }
        // The category was taken back for the video that plays meanwhile. The headphones are
        // here now, so this second request is a short one.
        if ok, gaveWay, !holders.isEmpty {
            ask()
            return
        }
        gaveWay = false
        phase = ok ? .on : .off
        if !ok { try? AVAudioSession.sharedInstance().setCategory(.soloAmbient) }
        _ = hasHeadphones(fresh: true)
        let all = waiting
        waiting = []
        for then in all { then(ok) }
        if holders.isEmpty { releaseSoon() }
    }

    /// The answer takes too long: play like any app does, through whatever is connected. The
    /// request stays open.
    static func playMeanwhile() {
        guard phase == .asking, !gaveWay else { return }
        gaveWay = true
        PlaybackLog.add("no answer yet, playing without")
        try? AVAudioSession.sharedInstance().setCategory(.soloAmbient)
    }

    static func release(_ holder: UUID) {
        guard holders.remove(holder) != nil, holders.isEmpty else { return }
        releaseSoon()
    }

    private static func releaseSoon() {
        releasing?.cancel()
        releasing = Task {
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            guard !Task.isCancelled else { return }
            letGo()
        }
    }

    /// Whatever played before (music on the iPhone) may go on.
    private static func letGo() {
        guard holders.isEmpty, phase == .on else { return }
        phase = .off
        PlaybackLog.add("session released")
        let session = AVAudioSession.sharedInstance()
        try? session.setActive(false, options: .notifyOthersOnDeactivation)
        try? session.setCategory(.soloAmbient)
    }

    private static func observe() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: nil, queue: .main) { note in
            let began = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                == AVAudioSession.InterruptionType.began.rawValue
            Task { @MainActor in
                PlaybackLog.add("interruption \(began ? "began" : "ended")")
                if began, phase == .on { phase = .off }
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,
                                            object: nil, queue: .main) { note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt ?? 0
            Task { @MainActor in
                _ = hasHeadphones(fresh: true)
                PlaybackLog.add("route \(route), reason \(reason)")
            }
        })
        observers.append(center.addObserver(forName: WKApplication.didEnterBackgroundNotification,
                                            object: nil, queue: .main) { _ in
            Task { @MainActor in letGo() }
        })
    }
}
