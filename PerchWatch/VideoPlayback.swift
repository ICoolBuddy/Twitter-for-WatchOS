import Foundation
import AVFoundation
import MediaPlayer
import Combine
import WatchKit
import XKit

/// Playback for a post's video on the Watch.
///
/// The quality is chosen once, before playing, from the measured link speed
/// (and remembered per post). It used to step up mid-play by swapping the
/// player item, which rebuffered and showed black frames each time; a single
/// item for the whole playback is what makes the player behave.
@MainActor
final class VideoPlayback: ObservableObject {
    let player: AVPlayer
    /// The same player, when it is the playlist's.
    private var queue: AVQueuePlayer? { player as? AVQueuePlayer }

    /// 0…1 of the video that is downloaded/buffered (drives the loading bar).
    @Published private(set) var buffered: Double = 0
    /// True until the first frame has really been shown (poster + bar on top).
    @Published private(set) var loading = true
    /// Playback began and now waits for the network.
    @Published private(set) var stalled = false
    private var waitingSince: Date?
    @Published private(set) var failed: String?
    /// The Watch's output volume 0…1 (the crown changes it through
    /// `SystemVolumeControl`); the player itself always plays at full gain.
    @Published private(set) var systemVolume: Float = AVAudioSession.sharedInstance().outputVolume
    private var volumeObservation: NSKeyValueObservation?
    // Not published: the page draws none of these (the system player has its own
    // controls); they feed Now Playing and the remote commands only.
    private(set) var endedFlag = false
    private(set) var position: Double = 0
    private(set) var duration: Double = 0
    private(set) var isPlaying = false
    /// Told to play, also while it still buffers: what the next press on the headphones changes. Not asked
    /// of the player at that moment: the system player may have answered the same press already.
    private var runs = false

    private var levels: [XVideoVariant] = []
    private var mediaId: String?
    private var ticker: Task<Void, Never>?
    /// Where an in-flight crown scrub is going. While set, the ticker does not
    /// overwrite `position` with the player's (older) time, so consecutive crown
    /// turns add up instead of snapping back.
    private var scrubTarget: Double?
    private var seekToken = 0
    /// A video request that failed on the network is retried once by itself, and
    /// then only by tapping the message: the Watch reaches the CDN through the
    /// iPhone, and the first request does time out now and then (NSURLError
    /// -1001) without anything being wrong with the post.
    private var retriedNetworkFailure = false
    private var retryTask: Task<Void, Never>?

    /// Now Playing text and the remote-command handlers registered for it.
    private var title: String?
    private var caption: String?
    private var commandTokens: [(MPRemoteCommand, Any)] = []
    private var lastNowPlaying = Date.distantPast
    /// Silence looped while paused so watchOS keeps the headphones on the Watch instead
    /// of giving them back to a nearby iPhone, and the timer that ends the hold.
    private var silence: AVAudioPlayer?
    private var holdLimit: Task<Void, Never>?
    private var holdingSilence: Bool { silence != nil }
    /// One second of 16-bit mono PCM silence as a WAV file.
    private static let silentWave: Data = {
        let rate: UInt32 = 44_100
        let channels: UInt16 = 1
        let bits: UInt16 = 16
        let bytes = Int(rate) * Int(channels) * Int(bits / 8)
        var data = Data()
        func text(_ value: String) { data.append(contentsOf: value.utf8) }
        func u32(_ value: UInt32) {
            var x = value.littleEndian
            withUnsafeBytes(of: &x) { data.append(contentsOf: $0) }
        }
        func u16(_ value: UInt16) {
            var x = value.littleEndian
            withUnsafeBytes(of: &x) { data.append(contentsOf: $0) }
        }
        text("RIFF"); u32(UInt32(36 + bytes)); text("WAVEfmt ")
        u32(16); u16(1); u16(channels); u32(rate)
        u32(rate * UInt32(channels) * UInt32(bits / 8)); u16(channels * (bits / 8)); u16(bits)
        text("data"); u32(UInt32(bytes))
        data.append(Data(count: bytes))
        return data
    }()
    /// The sound may go on outside the app, right now.
    private var backgroundSession: Bool { BackgroundAudio.isReady }
    private var wasReady = false
    private let holder = UUID()
    /// It has sound, so watchOS shows it in Now Playing, with or without our title.
    private var hasSound = false
    /// Between asking for the audio session and its answer.
    private var askingSession = false
    /// Which question an answer belongs to.
    private var question = 0
    /// The reader pressed pause. Everything else that stops the player (the audio session
    /// changing, a call, Siri) is not their wish, and the video goes on afterwards.
    private var readerPaused = false
    private var interrupted = false
    /// Loaded and told to play, but not playing.
    private var stuckSince: Date?
    private var joinAttempts = 0
    private var lastJoin = Date.distantPast
    /// "No" twice (the route picker closed): do not ask at every Play.
    private var refusals = 0
    private var titleTask: Task<Void, Never>?
    /// Played from the copy on the Watch (`VideoStore`), not from the network.
    private(set) var isStored = false
    private var keepAsked = false
    /// The playlist: these are played one after the other and start over (`startClips`).
    private var clips: [PlaylistClip] = []
    /// In the player's queue; the first one is on.
    private var queued: [(item: AVPlayerItem, clip: PlaylistClip)] = []
    private var nextClip = 0
    private var unplayable: Set<String> = []
    /// Which of the playlists this is, for the place it was left at.
    private var list = 0
    private var startSecond: Double?
    private var rememberedAt = Date.distantPast
    /// The clip Now Playing names.
    private var namedClip: String?
    /// The page is on screen. The audio session can take seconds to start (the route
    /// picker): a video that was swiped away meanwhile must not begin to play.
    private var wantsPlayback = false

    /// Quality level used per post, for this app run.
    private static var chosenLevel: [String: Int] = [:]

    // MARK: Lifecycle

    init(playlist: Bool = false) {
        player = playlist ? AVQueuePlayer() : AVPlayer()
    }

    func start(_ media: XMedia, title: String? = nil, caption: String? = nil, clips: [PlaylistClip] = []) {
        wantsPlayback = true
        if mediaId == media.id {
            dropHold("start")
            readerPaused = false
            runs = true
            player.play()
            startTicker()
            // `stop()` dropped Now Playing when the page was left: restore it.
            if hasSound {
                registerRemoteCommands()
                keepTitle()
            }
            return
        }
        stop()
        wantsPlayback = true
        mediaId = media.id
        retriedNetworkFailure = false
        endedFlag = false
        loading = true
        buffered = 0
        failed = nil
        position = 0
        duration = 0
        scrubTarget = nil
        if media.url.isFileURL {
            // A saved video: one local file, no variants and no quality choice.
            levels = [XVideoVariant(url: media.url, bitrate: nil, contentType: "video/mp4")]
        } else {
            levels = media.variants
                .filter { $0.contentType == "video/mp4" }
                .sorted { ($0.bitrate ?? 0) < ($1.bitrate ?? 0) }
        }
        guard !levels.isEmpty else {
            failed = "Video unavailable"
            return
        }
        hasSound = media.type == .video
        joinAttempts = 0
        refusals = 0
        wasReady = false
        lastJoin = .distantPast
        keepAsked = false
        readerPaused = false
        runs = true
        interrupted = false
        stuckSince = nil
        VideoStore.shared.makeWay(for: media.id)
        let level = Self.chosenLevel[media.id] ?? pickLevel()
        Self.chosenLevel[media.id] = level
        let stored = media.url.isFileURL ? nil : VideoStore.shared.file(for: media.id)
        isStored = stored != nil
        self.clips = clips
        if clips.isEmpty {
            player.replaceCurrentItem(with: AVPlayerItem(url: stored ?? levels[level].url))
        } else {
            list = PlaylistStore.shared.current
            startClips()
        }
        player.volume = 1
        observeSystemVolume()
        isGIF = media.type == .gif
        observeEnd()
        // What loops never pauses at the end: that keeps the system player's end-of-video
        // controls from popping up, and the sound session alive in the background.
        player.actionAtItemEnd = !clips.isEmpty ? .advance : loops ? .none : .pause
        player.audiovisualBackgroundPlaybackPolicy = .automatic
        self.title = title
        self.caption = caption
        startTicker()

        // Videos with sound play like music: the long-form audio session keeps
        // them going with the wrist down / in the background. GIFs are silent.
        guard media.type == .video else {
            player.play()
            return
        }
        log(isStored ? "open, stored" : "open")
        // Now, not with the headphones' answer: that can come late or never.
        registerRemoteCommands()
        keepTitle()
        // Headphones can take many seconds to answer: `playIfStuck` does not wait for ever.
        askForSession()
    }

    /// The playlist: its videos back to back, the next ones already waiting, and the first one
    /// again after the last. Not one joined timeline: the player draws everything on it in the
    /// shape of the first video, also with a track per shape (simulator, 2026-12-24).
    private func startClips() {
        unplayable = []
        let place = PlaylistStore.shared.place(in: clips, list: list)
        lineUp(from: place?.index ?? 0, at: place?.second)
    }

    private func lineUp(from index: Int, at second: Double? = nil) {
        queue?.removeAllItems()
        queued = []
        nextClip = index
        startSecond = second
        namedClip = nil
        feedClips()
    }

    /// Next and previous, from the headphones or Now Playing. Like Apple's Music: "previous"
    /// starts the video again unless it has only just begun.
    func step(_ by: Int) {
        guard let now = queued.first?.clip, let place = clips.firstIndex(of: now) else { return }
        if by < 0, position > 3 {
            scrub(bySeconds: -position)
        } else {
            var target = place
            repeat {
                target = (target + by + clips.count) % clips.count
            } while unplayable.contains(clips[target].id) && target != place
            lineUp(from: target)
            position = 0
            duration = 0
            log("stepped")
            rememberPlace(now: true)
        }
        resume()
        keepTitle()
    }

    /// Where the playlist goes on the next time, also when watchOS closes Perch meanwhile.
    private func rememberPlace(now: Bool = false) {
        guard let clip = queued.first?.clip, !loading,
              now || Date().timeIntervalSince(rememberedAt) > 10 else { return }
        rememberedAt = Date()
        // The very beginning is no place to go on from.
        let begins = clip.id == clips.first?.id && position < 3
        PlaylistStore.shared.remember(begins ? nil : PlaylistStore.Place(clip: clip.id, second: position), list: list)
    }

    /// Drops what has been played and fills up. True when another video is on now.
    @discardableResult
    private func feedClips() -> Bool {
        guard let queue, !clips.isEmpty, unplayable.count < clips.count else { return false }
        let before = queued.first?.item
        if let now = queue.currentItem, let place = queued.firstIndex(where: { $0.item === now }) {
            noteFailed(queued.prefix(place))
            queued.removeFirst(place)
        } else if queue.items().isEmpty {
            noteFailed(queued[...])
            queued = []
        }
        guard unplayable.count < clips.count else {
            queue.removeAllItems()
            queued = []
            failed = "Videos unavailable"
            return false
        }
        // Three: a clip of a second or two must not run the queue dry with the wrist down.
        while queued.count < 3 {
            let clip = clips[nextClip % clips.count]
            nextClip = (nextClip + 1) % clips.count
            guard !unplayable.contains(clip.id) else { continue }
            let item = AVPlayerItem(url: clip.file)
            if let second = startSecond {
                startSecond = nil
                item.seek(to: CMTime(seconds: second, preferredTimescale: 600), completionHandler: nil)
            }
            guard queue.canInsert(item, after: nil) else { break }
            queue.insert(item, after: nil)
            queued.append((item, clip))
        }
        return before != nil && queued.first?.item !== before
    }

    /// The queue can drop a broken file by itself, before the ticker sees it.
    private func noteFailed(_ gone: ArraySlice<(item: AVPlayerItem, clip: PlaylistClip)>) {
        for entry in gone where entry.item.status == .failed { unplayable.insert(entry.clip.id) }
    }

    private func clipChanged() {
        guard feedClips() else { return }
        position = 0
        duration = 0
        rememberPlace(now: true)
        keepTitle()
        log("next video")
    }

    /// A file that cannot be played is passed over; with none left there is something to say.
    private func skipClip() {
        guard let bad = queued.first?.clip else { return }
        unplayable.insert(bad.id)
        log("not playable")
        guard unplayable.count < clips.count else {
            queue?.removeAllItems()
            queued = []
            failed = "Videos unavailable"
            return
        }
        queue?.advanceToNextItem()
        clipChanged()
    }

    private func askForSession() {
        guard hasSound, let id = mediaId else { return }
        askingSession = true
        question += 1
        let asked = question
        setPolicy()
        BackgroundAudio.hold(holder) { [weak self] ok in
            guard let self, self.mediaId == id, self.question == asked else { return }
            self.askingSession = false
            self.lastJoin = Date()
            if !ok { self.refusals += 1 }
            self.noticeSession()
            self.setPolicy()
            guard self.wantsPlayback else { return }
            if !self.endedFlag, !self.readerPaused { self.player.play() }
            // Paused before the headphones had answered: from now on they have to be kept.
            if self.readerPaused { self.startHold() }
            self.registerRemoteCommands()
            self.keepTitle()
        }
    }

    /// Left to itself the system pauses a video when its app leaves the screen, also with a
    /// background audio session (owner, 2026-12-24). While the answer is open: hope for yes.
    private func setPolicy() {
        let policy: AVPlayerAudiovisualBackgroundPlaybackPolicy =
            askingSession || backgroundSession ? .continuesIfPossible : .automatic
        if player.audiovisualBackgroundPlaybackPolicy != policy { player.audiovisualBackgroundPlaybackPolicy = policy }
    }

    /// Headphones came or went while the session is active.
    private func noticeSession() {
        let ready = backgroundSession
        guard ready != wasReady else { return }
        wasReady = ready
        setPolicy()
        if ready { keepTitle() } else { dropHold("session off") }
    }

    /// Loop digital silence while paused: after 10-15 s without sound watchOS lets the
    /// headphones go back to the iPhone, and every later press goes there (log, 2026-12-24).
    /// Kept for at most 5 minutes so the Watch can sleep afterwards.
    private func startHold() {
        guard hasSound, wantsPlayback, !endedFlag, !interrupted, !askingSession, silence == nil,
              BackgroundAudio.isReady, BackgroundAudio.hasHeadphones(fresh: true) else { return }
        do {
            let player = try AVAudioPlayer(data: Self.silentWave)
            player.numberOfLoops = -1
            player.volume = 1
            guard player.prepareToPlay(), player.play() else {
                log("hold failed to start")
                return
            }
            silence = player
            log("hold on")
            holdLimit?.cancel()
            holdLimit = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 300_000_000_000)
                guard !Task.isCancelled else { return }
                self?.dropHold("5 min")
            }
        } catch {
            log("hold failed \((error as NSError).code)")
        }
    }

    private func dropHold(_ why: String) {
        holdLimit?.cancel()
        holdLimit = nil
        guard let silence else { return }
        self.silence = nil
        silence.stop()
        log("hold off, \(why)")
    }

    private func log(_ what: String) {
        guard hasSound else { return }
        let status = switch player.timeControlStatus {
        case .paused: "paused"
        case .playing: "playing"
        case .waitingToPlayAtSpecifiedRate: "waiting"
        @unknown default: "?"
        }
        PlaybackLog.add("\(what): \(status) at \(Int(position)) s, background \(backgroundSession ? "yes" : askingSession ? "asked" : "no")"
            + "\(loading ? ", loading" : "")\(readerPaused ? ", by hand" : ""), \(BackgroundAudio.route)")
    }

    /// The player stopped by itself or by the reader's hand (the system player does not say).
    private func noticePause() {
        guard player.timeControlStatus == .paused, !endedFlag, !interrupted, !loading else { return }
        // A session being set up stops the player for a moment.
        if askingSession, Date().timeIntervalSince(BackgroundAudio.askedAt) < 1.5 { return }
        // Leaving the app is not a pause either.
        guard WKApplication.shared().applicationState == .active else { return }
        readerPaused = true
        startHold()
    }

    /// Loaded, and nothing happens: the headphones never answered, or the play was lost.
    private func playIfStuck(_ item: AVPlayerItem, playing: Bool, fraction: Double) {
        guard loading, wantsPlayback, !playing, !readerPaused, !interrupted, item.status == .readyToPlay,
              item.isPlaybackLikelyToKeepUp || fraction > 0.98 else { stuckSince = nil; return }
        let since = stuckSince ?? Date()
        stuckSince = since
        guard Date().timeIntervalSince(since) > (askingSession ? 3 : 2) else { return }
        stuckSince = nil
        // Without the headphones, then; their answer still counts when it comes.
        if askingSession { BackgroundAudio.playMeanwhile() }
        player.playImmediately(atRate: 1)
    }

    /// The answer was no, and now there are headphones.
    private func joinBackgroundIfPossible() {
        guard hasSound, !backgroundSession, !askingSession, wantsPlayback, isPlaying,
              joinAttempts < 3, Date().timeIntervalSince(lastJoin) > 3,
              BackgroundAudio.isWanted, BackgroundAudio.hasHeadphones() else { return }
        joinAttempts += 1
        lastJoin = Date()
        askForSession()
    }

    /// The system player writes its own Now Playing entry, without a title, when a video starts
    /// and when it starts again; a moment later than we do. So ours is written again after it.
    private func keepTitle() {
        updateNowPlaying(force: true)
        titleTask?.cancel()
        titleTask = Task { [weak self] in
            for pause in [300_000_000, 700_000_000, 1_500_000_000] as [UInt64] {
                try? await Task.sleep(nanoseconds: pause)
                guard !Task.isCancelled, let self, self.wantsPlayback else { return }
                self.updateNowPlaying(force: true)
            }
        }
    }

    /// The best variant the measured link carries with headroom; with no recent
    /// measurement, one step above the lowest (never a blurry 240p by default).
    private func pickLevel() -> Int {
        let fallback = levels.count >= 3 ? 1 : 0
        guard let bytesPerSecond = LinkBudget.bytesPerSecond, bytesPerSecond * 8 > 8_000 else { return fallback }
        let bitsPerSecond = bytesPerSecond * 8
        var best = 0
        for (i, v) in levels.enumerated() where Double(v.bitrate ?? 0) * 1.5 <= bitsPerSecond {
            best = i
        }
        return best
    }

    /// Leaving the page (swiping to another attachment): pause and stop advertising a
    /// playback that is not happening. The audio session stays up so coming back keeps
    /// background audio; `teardown` (the viewer closing) releases it.
    func stop() {
        rememberPlace(now: true)
        dropHold("closed")
        wantsPlayback = false
        runs = false
        ticker?.cancel()
        ticker = nil
        // A retry armed just before the swipe used to start this video again, with sound,
        // behind the page the reader had moved to. The next visit may retry once more.
        if let pending = retryTask {
            pending.cancel()
            retryTask = nil
            retriedNetworkFailure = false
        }
        player.pause()
        waitingSince = nil
        stalled = false
        titleTask?.cancel()
        if hasSound { clearNowPlaying() }
    }

    /// A failure the reader can clear by tapping the message.
    func retry() {
        retriedNetworkFailure = true      // one automatic retry, then only taps
        dropHold("retry")
        readerPaused = false
        // As in `resume`: after a call or Siri the sound needs a new session.
        let needsSession = interrupted && hasSound
        interrupted = false
        reloadItem()
        if needsSession { askForSession() }
    }

    /// Rebuilds the item at the level already chosen for this post. A fresh item
    /// is what clears a network error: AVPlayer does not recover one by itself.
    private func reloadItem() {
        guard let mediaId, !levels.isEmpty else { return }
        retryTask?.cancel()
        retryTask = nil
        let level = Self.chosenLevel[mediaId] ?? pickLevel()
        Self.chosenLevel[mediaId] = level
        failed = nil
        loading = true
        buffered = 0
        duration = 0
        let left = position         // it failed half way: go on there
        position = 0
        scrubTarget = nil
        if clips.isEmpty {
            let item = AVPlayerItem(url: levels[level].url)
            if left > 1 { item.seek(to: CMTime(seconds: left, preferredTimescale: 600), completionHandler: nil) }
            player.replaceCurrentItem(with: item)
        } else {
            startClips()
        }
        // A video that failed while it was paused stays paused.
        if !readerPaused, !interrupted { player.play() }
        startTicker()
    }

    /// Called by the view when the page goes away for good.
    func teardown() {
        log("closed")
        stop()
        question += 1
        BackgroundAudio.release(holder)
        retryTask?.cancel()
        retryTask = nil
        clips = []
        queued = []
        queue?.removeAllItems()
        player.replaceCurrentItem(with: nil)
        mediaId = nil
        askingSession = false
        hasSound = false
        loading = true
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        volumeObservation?.invalidate()
        volumeObservation = nil
        clearNowPlaying()
    }

    // MARK: Now Playing (watch Now Playing app, Bluetooth controls)

    private func registerRemoteCommands() {
        guard commandTokens.isEmpty else { return }
        let center = MPRemoteCommandCenter.shared()
        func on(_ name: String, _ command: MPRemoteCommand, _ action: @escaping @MainActor (VideoPlayback) -> Void) {
            command.isEnabled = true
            let token = command.addTarget { [weak self] _ in
                let press: @MainActor () -> Void = {
                    guard let self else { return }
                    self.log("button \(name)")
                    action(self)
                    self.updateNowPlaying(force: true)
                }
                // At once: paused in the background the app may be put to sleep again right after this.
                if Thread.isMainThread {
                    MainActor.assumeIsolated(press)
                } else {
                    Task { @MainActor in press() }
                }
                return .success
            }
            commandTokens.append((command, token))
        }
        on("play", center.playCommand) { $0.resume() }
        on("pause", center.pauseCommand) { $0.pauseFromHeadphones() }
        on("play/pause", center.togglePlayPauseCommand) { $0.togglePlayPause() }
        center.skipForwardCommand.preferredIntervals = [15]
        center.skipBackwardCommand.preferredIntervals = [15]
        on("+15", center.skipForwardCommand) { _ = $0.scrub(bySeconds: 15) }
        on("-15", center.skipBackwardCommand) { _ = $0.scrub(bySeconds: -15) }
        // Two and three presses on the headphones. A single video has no next one: 15 seconds.
        on("next", center.nextTrackCommand) { $0.skip(1) }
        on("previous", center.previousTrackCommand) { $0.skip(-1) }
    }

    private func skip(_ by: Int) {
        if clips.isEmpty { scrub(bySeconds: Double(by) * 15) } else { step(by) }
    }

    private func pauseByHand() {
        readerPaused = true
        runs = false
        checking?.cancel()
        startHold()
        player.pause()
        // The system player writes its own entry on a pause too, and the next press has to come here.
        keepTitle()
    }

    /// While the silent hold runs the system may still count the sound as playing and send
    /// "pause" for the next press. That press means play, unless the headphones have left.
    private func pauseFromHeadphones() {
        guard holdingSilence else { pauseByHand(); return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard let self, self.holdingSilence, self.wantsPlayback, !self.endedFlag, self.readerPaused,
                  BackgroundAudio.hasHeadphones(fresh: true) else { return }
            self.log("hold: pause press means play")
            self.resume()
        }
    }

    private var checking: Task<Void, Never>?

    /// Play was pressed: it has to play. The headphones may have gone back to the iPhone during the pause.
    private func makeSureItPlays() {
        checking?.cancel()
        checking = Task { [weak self] in
            for (turn, pause) in ([700_000_000, 2_500_000_000] as [UInt64]).enumerated() {
                try? await Task.sleep(nanoseconds: pause)
                guard !Task.isCancelled, let self, self.wantsPlayback, !self.readerPaused, !self.endedFlag,
                      !self.interrupted, self.failed == nil, self.player.timeControlStatus == .paused else { return }
                self.log("still paused")
                if turn == 0, self.hasSound {
                    if !self.askingSession { self.askForSession() }
                } else {
                    BackgroundAudio.playMeanwhile()
                    self.player.play()
                }
            }
        }
    }

    private func resume() {
        dropHold("play")
        readerPaused = false
        runs = true
        defer { makeSureItPlays() }
        // A call or Siri ended the session: without a new one the sound stays off.
        if interrupted, hasSound {
            interrupted = false
            if endedFlag { replay() }
            askForSession()
        } else {
            if endedFlag { replay() } else { player.play() }
            if hasSound, BackgroundAudio.isWanted, !backgroundSession, !askingSession, refusals < 2 { askForSession() }
        }
    }

    private func updateNowPlaying(force: Bool = false) {
        guard hasSound, wantsPlayback else { return }
        let now = Date()
        let lost = MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyTitle] == nil
        // In the playlist: the author and text of the video that is on right now.
        let clip = queued.first?.clip
        guard force || lost || clip?.id != namedClip || now.timeIntervalSince(lastNowPlaying) > 4 else { return }
        lastNowPlaying = now
        namedClip = clip?.id
        let title = clip?.author ?? self.title
        let caption = clip?.text ?? self.caption
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title ?? "Video",
            MPNowPlayingInfoPropertyElapsedPlaybackTime: position,
            MPNowPlayingInfoPropertyPlaybackRate: player.rate > 0 ? 1.0 : 0.0,
        ]
        if duration > 0 { info[MPMediaItemPropertyPlaybackDuration] = duration }
        if let caption, !caption.isEmpty {
            let line = caption.split(whereSeparator: { $0.isNewline }).joined(separator: " ")
            info[MPMediaItemPropertyArtist] = String(line.prefix(120))
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
        for (command, _) in commandTokens where !command.isEnabled { command.isEnabled = true }
    }

    private func clearNowPlaying() {
        checking?.cancel()
        for (command, token) in commandTokens { command.removeTarget(token) }
        commandTokens.removeAll()
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: Controls

    func togglePlayPause() {
        if runs { pauseByHand() } else { resume() }
        isPlaying = player.timeControlStatus == .playing || player.rate > 0
        // The ticker sees no change any more, so its part is done here.
        log(isPlaying ? "plays, by hand" : "paused, by hand")
        if isPlaying { keepTitle() }
        updateNowPlaying(force: true)
    }

    func replay() {
        dropHold("replay")
        runs = true
        endedFlag = false
        // Until the seek is done the player still tells the old time.
        position = 0
        scrubTarget = 0
        seekToken += 1
        let token = seekToken
        player.seek(to: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.seekToken == token else { return }
                self.scrubTarget = nil
            }
        }
        player.play()
    }

    // MARK: The end, and leaving the app

    private var isGIF = false
    /// Read at the end, so the setting also counts for a video that is already playing.
    private var loops: Bool { isGIF || PerchSettings.isOn(PerchSettings.loopVideos) }
    private var observers: [NSObjectProtocol] = []

    /// Here and not in the view: a view does not have to be up to date in the background.
    private func observeEnd() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification,
                                            object: nil, queue: .main) { [weak self] note in
            let item = note.object as? AVPlayerItem
            Task { @MainActor in
                guard let self, let item, self.wantsPlayback else { return }
                // The queue may already have moved on to the next video.
                if !self.clips.isEmpty {
                    self.clipChanged()
                    return
                }
                guard item === self.player.currentItem else { return }
                if self.loops {
                    self.replay()
                    self.keepTitle()
                } else {
                    self.endedFlag = true
                }
            }
        })
        observers.append(center.addObserver(forName: WKApplication.didEnterBackgroundNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                // The last chance to write before the app may be suspended.
                self?.updateNowPlaying(force: true)
                self?.rememberPlace(now: true)
                self?.log("left Perch")
                self?.goOnInBackground()
            }
        })
        observers.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
                                            object: nil, queue: .main) { [weak self] note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt)
                .flatMap(AVAudioSession.InterruptionType.init(rawValue:))
            let options = AVAudioSession.InterruptionOptions(
                rawValue: note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            Task { @MainActor in self?.interruption(type, goOn: options.contains(.shouldResume)) }
        })
    }

    /// A call, an alarm or Siri.
    private func interruption(_ type: AVAudioSession.InterruptionType?, goOn: Bool) {
        guard hasSound, wantsPlayback else { return }
        if type == .began {
            dropHold("interrupted")
            interrupted = true
        } else if type == .ended, goOn, interrupted, !readerPaused, !endedFlag {
            resume()
        }
    }

    /// Should the system have paused it all the same: what the reader did by hand with Play
    /// in Now Playing. A video they had paused themselves stays paused.
    private func goOnInBackground() {
        guard hasSound, wantsPlayback, !readerPaused, !endedFlag else { return }
        Task { [weak self] in
            for pause in [500_000_000, 1_000_000_000, 2_500_000_000] as [UInt64] {
                try? await Task.sleep(nanoseconds: pause)
                guard let self, self.wantsPlayback, !self.endedFlag, !self.readerPaused, !self.interrupted,
                      WKApplication.shared().applicationState != .active else { return }
                self.log("outside")
                if self.backgroundSession, self.player.timeControlStatus == .paused {
                    self.player.play()
                    self.updateNowPlaying(force: true)
                }
            }
        }
    }

    /// Scrub by a number of seconds (positive = forward), clamped to the video.
    /// Returns the new target position.
    @discardableResult
    func scrub(bySeconds seconds: Double) -> Double {
        guard duration > 0 else { return position }
        endedFlag = false
        let from = scrubTarget ?? position
        let target = min(max(0, from + seconds), max(0, duration - 0.2))
        scrubTarget = target
        position = target
        seekToken += 1
        let token = seekToken
        // A little tolerance: exact seeks on a streamed MP4 are slow and queue up.
        let tolerance = CMTime(seconds: 0.25, preferredTimescale: 600)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: tolerance, toleranceAfter: tolerance) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.seekToken == token else { return }
                self.scrubTarget = nil
            }
        }
        return target
    }

    private func observeSystemVolume() {
        guard volumeObservation == nil else { return }
        systemVolume = AVAudioSession.sharedInstance().outputVolume
        volumeObservation = AVAudioSession.sharedInstance().observe(\.outputVolume, options: [.new]) { [weak self] session, _ in
            let value = session.outputVolume
            Task { @MainActor in self?.systemVolume = value }
        }
    }

    // MARK: Progress

    private func startTicker() {
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                // 4 Hz only while the clock moves: a paused or ended page has nothing
                // to report, and every @Published write re-renders the page.
                // Wrist down with the sound going on: only Now Playing needs to know.
                let moving = (self?.isPlaying ?? false) || (self?.loading ?? false)
                let visible = WKApplication.shared().applicationState != .background
                let interval: UInt64 = moving && visible ? 250_000_000 : 1_000_000_000
                try? await Task.sleep(nanoseconds: interval)
                guard let self, !Task.isCancelled else { return }
                self.tick()
            }
        }
    }

    private func tick() {
        if !clips.isEmpty { clipChanged() }
        guard let item = player.currentItem else { return }
        if item.status == .failed {
            if !clips.isEmpty {
                skipClip()
                return
            }
            // The kept copy cannot be played: away with it, and stream as before.
            if isStored, let mediaId {
                isStored = false
                VideoStore.shared.remove(mediaId)
                reloadItem()
                return
            }
            let error = item.error as NSError?
            let network = error?.domain == NSURLErrorDomain
            if network, !retriedNetworkFailure, mediaId != nil, !levels.isEmpty {
                retriedNetworkFailure = true
                retryTask?.cancel()
                retryTask = Task { [weak self] in
                    try? await Task.sleep(nanoseconds: 800_000_000)
                    guard !Task.isCancelled, let self else { return }
                    self.retryTask = nil
                    self.reloadItem()
                }
                return
            }
            if failed == nil {
                failed = network ? "Couldn't load the video" : "Video unavailable"
                log("failed: \(error?.domain ?? "?") \(error?.code ?? 0)")
            }
            return
        }

        // Assign only real changes: @Published re-renders on every write, equal or not.
        let length = item.duration.seconds
        if length.isFinite, length > 0, abs(length - duration) > 0.01 { duration = length }
        let now = player.currentTime().seconds
        if scrubTarget == nil, now.isFinite, abs(now - position) > 0.05 { position = now }
        rememberPlace()
        let playing = player.timeControlStatus == .playing
        // Play in the system player's own controls does not come through here: the silence went on beside
        // the video, and the next press on the headphones was taken for its end. The rate is 0 at once
        // after a pause, also while the status still says "playing".
        if playing, player.rate > 0 { dropHold("plays") }
        // While the headphones are asked the player waits, but it is going to play.
        if !askingSession || playing { runs = player.timeControlStatus != .paused }
        // Replayed or scrubbed back with the system player's own controls: no
        // longer ended, so a later Play (Now Playing, Bluetooth) must not restart.
        if endedFlag, playing { endedFlag = false }
        if isPlaying != playing {
            isPlaying = playing
            if playing {
                let again = readerPaused || interrupted
                readerPaused = false
                interrupted = false
                keepTitle()
                log("plays")
                // Pressed Play again: the headphones may have gone back to the iPhone.
                if again, !askingSession, !backgroundSession, refusals < 2 { askForSession() }
            } else {
                noticePause()
                if readerPaused { runs = false }
                log("stopped")
                keepTitle()
            }
        } else {
            updateNowPlaying()
        }

        if loading, length.isFinite, length > 0 {
            let fraction = min(1, max(0, bufferedSeconds(item) / length))
            if abs(fraction - buffered) > 0.01 { buffered = fraction }
            playIfStuck(item, playing: playing, fraction: fraction)
        }

        // "Playing" is reported a moment before the first frame is on screen;
        // keep the poster until the clock has really moved, so the reader never
        // sees the player's black frame.
        if loading, playing, now > 0.15 { loading = false }

        if hasSound { noticeSession() }
        if playing { joinBackgroundIfPossible() }
        if !loading, !isStored, !keepAsked, let mediaId, length.isFinite, length > 0,
           bufferedSeconds(item) >= length - 0.5, let level = Self.chosenLevel[mediaId], levels.indices.contains(level) {
            keepAsked = VideoStore.shared.keep(mediaId, from: levels[level], seconds: length)
        }

        // Out of data in the middle: without a word it looks frozen.
        if !loading, player.timeControlStatus == .waitingToPlayAtSpecifiedRate {
            let since = waitingSince ?? Date()
            waitingSince = since
            if !stalled, Date().timeIntervalSince(since) > 0.8 { stalled = true }
        } else {
            waitingSince = nil
            if stalled { stalled = false }
        }
    }

    private func bufferedSeconds(_ item: AVPlayerItem) -> Double {
        item.loadedTimeRanges.compactMap { $0.timeRangeValue }
            .map { CMTimeGetSeconds($0.start) + CMTimeGetSeconds($0.duration) }
            .max() ?? 0
    }
}
