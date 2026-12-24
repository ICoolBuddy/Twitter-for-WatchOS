import SwiftUI
import WatchKit
import XKit

/// Pull-to-refresh for watchOS scroll views (watchOS accepts `.refreshable` but
/// draws nothing). Like iOS: pull past the threshold (the rim of the screen fills from
/// the top down both sides and closes with a haptic when it is far enough, see `PullRim`)
/// and the refresh starts when you *let go*, not the moment the threshold is crossed.
///
/// The Digital Crown is the primary input on the Watch, so it gets its own path:
/// turning it up at the top rubber-bands a few points per detent, those add up,
/// and the refresh starts as soon as there is enough travel — no "release" wait
/// (watchOS never reports one for the crown) and a much shorter travel than a
/// finger needs. If the crown stops short, the rim empties itself after a moment
/// instead of staying lit until the next scroll.
struct PullToRefresh: ViewModifier {
    let isRefreshing: Bool
    /// False on the two home feeds (only the scripted pull of the UI tests asks).
    var isPushedList = true
    let action: () async -> Void

    /// A full finger pull (points of overscroll). The rim follows the finger both ways.
    static let threshold: CGFloat = 36
    /// A closed rim opens again only when the finger or the crown is clearly back (a part of
    /// the full pull): right at the threshold a tremble opened and closed it, with a tap each.
    static let reopens: CGFloat = 0.85
    /// The rubber band is back at rest within this time.
    static let springTime: TimeInterval = 0.35
    /// More than one crown turn can stretch the list (27 points): this is a finger.
    static let onlyFinger: CGFloat = 40
    /// Crown rubber-band travel that counts as a full pull, added up over turns that
    /// began at the top. Half a turn stretches the list about 27 points (measured in
    /// the simulator), so this is one firm turn or two light ones.
    static let crownThreshold: CGFloat = 36
    /// A crown turn counts only once the list has been at the top this long: spinning
    /// up the feed and running into the top is not a pull.
    static let arrivalPause: TimeInterval = 0.4
    /// Let go short of the threshold: the rim and the travel are forgotten together after
    /// this long. What the rim no longer shows must not turn a later nudge into a refresh.
    static let crownIdle: UInt64 = {
        #if DEBUG
        // The UI tests need about 6 s for one crown turn.
        let test = UserDefaults.standard.double(forKey: "PerchCrownIdle")
        if test > 0 { return UInt64(test * 1_000_000_000) }
        #endif
        return 2_000_000_000
    }()

    @State private var tracker = OverscrollTracker()
    @State private var pull = PullState()
    @Environment(\.loadingGlow) private var glow
    @State private var idleTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .onAppear { pull.rim = glow.pull }
            .onDisappear { pull.reset() }
            .onScrollGeometryChange(for: CGFloat.self) { geo in
                // Overscroll: positive while dragged down past the top.
                -(geo.contentOffset.y + geo.contentInsets.top)
            } action: { _, overscroll in
                update(overscroll)
            }
            .onScrollPhaseChange { _, phase in phaseChanged(phase) }
            // No drag gesture here to tell a finger from the crown, not even a simultaneous
            // one: with it the list no longer followed the finger (measured 2026-12-20).
            #if DEBUG
            .task { await playPull() }
            #endif
            .onChange(of: isRefreshing) { _, refreshing in
                idleTask?.cancel()
                // Keep `last`: zeroing it made the spring-back frames read as a new
                // pull (delta from 0), which could fire a phantom second refresh.
                // The travel is spent: what was turned before or during a refresh must
                // not add to the next pull.
                tracker.crown = 0
                tracker.ready = false
                pull.reset()
                // A refresh that starts consumes every leftover frame of the pull;
                // `fired` blocks stray geometry events until the list is back at 0.
                tracker.fired = refreshing
            }
    }

    /// What this drag added to the crown's travel does not count: a finger goes by where it is.
    private func becomeFinger() {
        guard !tracker.finger else { return }
        tracker.finger = true
        tracker.crown = 0
        idleTask?.cancel()
    }

    private func phaseChanged(_ phase: ScrollPhase) {
        #if DEBUG
        PerchTrace.phase(phase)
        #endif
        // What counts for the crown is where the movement began.
        if phase == .interacting, !tracker.interacting {
            tracker.fromTop = !tracker.below && tracker.last >= -20
                && Date().timeIntervalSince(tracker.arrived) > Self.arrivalPause
            tracker.finger = false
        }
        // A pull that is being held stays, however long; the clock runs from letting go.
        if phase == .interacting { idleTask?.cancel() } else { scheduleCrownIdle() }
        if phase == .interacting, !tracker.interacting { tracker.peak = tracker.crown; tracker.sprung = nil }
        if phase != .interacting, tracker.interacting, !tracker.finger, tracker.crown < tracker.peak,
           tracker.last > -4, let sprung = tracker.sprung,
           sprung.timeIntervalSince(tracker.peakAt) < Self.springTime {
            // Too quick for a hand and it stopped at the top: that was the band springing back
            // inside the turn (never seen in the simulator), not a turn back.
            tracker.crown = tracker.peak
            tracker.ready = tracker.crown >= Self.crownThreshold
        }
        if phase != .interacting { tracker.crown = min(tracker.crown, Self.crownThreshold) }
        tracker.interacting = phase == .interacting
        // Do NOT zero the crown travel here: watchOS reports a crown turn as
        // `.interacting` too, and this reset (once per turn) is why ten turns
        // never added up (trace: 271 pt seen, counter stuck at 4).
        // Released (finger up) while the rim was closed: a real pull.
        if phase != .interacting, tracker.ready { fire() }
        // Momentum is not a pull. A fast flick to the top rubber-bands tens of
        // points while the finger is up; those frames used to count as crown
        // travel and fired a refresh on their own.
        tracker.decelerating = phase == .decelerating
        if tracker.decelerating {
            tracker.ready = false
            if tracker.fromTop, !tracker.finger {
                // The band unwinding after a turn: the travel waits for the next
                // turn. Zeroing it here is why only one hard spin could refresh.
                pull.set(tracker.crown / Self.crownThreshold)
                scheduleCrownIdle()
            } else {
                tracker.crown = 0
                pull.reset()
            }
        }
    }

    private func update(_ overscroll: CGFloat) {
        let t = tracker
        // The band dips a little below the top as it unwinds: only a real scroll into the
        // feed counts as leaving, or the next quick turn would be taken for an arrival.
        if overscroll < -80 { t.below = true; t.fromTop = false }
        if t.below, overscroll >= -4 { t.below = false; t.arrived = Date() }
        #if DEBUG
        PerchTrace.updates += 1
        PerchTrace.maxCrown = max(PerchTrace.maxCrown, t.crown)
        PerchTrace.maxOverscroll = max(PerchTrace.maxOverscroll, overscroll)
        if t.interacting { PerchTrace.iaFrames += 1 }
        if isRefreshing { PerchTrace.rFrames += 1 }
        PerchTrace.refresh = String(
            format: "ph%@ n%d mo%.1f o%.1f l%.1f c%.1f mx%.1f ia%d f%d r%d fires%d acc%d iaf%d rf%d ff%d z%d fg%d",
                                    PerchTrace.phases, PerchTrace.updates, Double(PerchTrace.maxOverscroll),
                                    Double(overscroll), Double(t.last),
                                    Double(t.crown),
                                    Double(PerchTrace.maxCrown),
                                    t.interacting ? 1 : 0, t.fired ? 1 : 0,
                                    isRefreshing ? 1 : 0, PerchTrace.fires,
                                    PerchTrace.acc, PerchTrace.iaFrames, PerchTrace.rFrames,
                                    PerchTrace.firedFrames, PerchTrace.zeroed,
                                    t.finger ? 1 : 0)
        #endif
        // A refresh started: the list springs back, and those frames must not
        // bring the arrow back, or it would sit there until the next scroll.
        if t.fired {
            #if DEBUG
            PerchTrace.firedFrames += 1
            #endif
            if overscroll <= 0 { t.fired = false; t.last = 0 }
            return
        }
        // A decelerating list is coasting: no credit, no indicator, no refresh. This is
        // what made "scroll fast to the top" refresh by itself.
        if t.decelerating {
            t.last = overscroll
            return
        }
        if t.interacting, overscroll > Self.onlyFinger { becomeFinger() }
        if t.interacting, t.finger {
            t.last = overscroll
            guard !isRefreshing else { return }
            let progress = max(0, overscroll) / Self.threshold
            if progress >= 1 { setReady(true) } else if progress < Self.reopens { setReady(false) }
            pull.set(t.ready ? 1 : progress)
            return
        }
        if overscroll > 0 {
            // Every point of a movement that began at the top adds up, across crown turns.
            // A frame with no phase at all counts only when it is small: tens of points
            // at once are a fling whose phase has not arrived yet.
            let delta = overscroll - t.last
            if delta > 0, !isRefreshing, t.interacting ? t.fromTop : delta <= 8 {
                // Not capped during a movement, so going back takes off exactly what was added
                // and the rim stays with the finger.
                // Back at rest quicker than a hand can turn: the band sprang back between two
                // clicks of one turn. What was gained before it counts on.
                if let sprung = t.sprung, sprung.timeIntervalSince(t.peakAt) < Self.springTime {
                    t.crown = max(t.crown, t.peak)
                }
                t.crown += delta
                t.peak = t.crown
                t.peakAt = Date()
                t.sprung = nil
                if !t.interacting { scheduleCrownIdle() }
                #if DEBUG
                PerchTrace.acc += 1
                #endif
            }
        } else if overscroll < -80 {
            // Clearly scrolled down the feed (half a viewport), not the crown band's
            // own undershoot: the top turns keep adding up across a slow crown.
            t.crown = 0
        }
        // Turned back: the travel goes down again, also past the top. Only during a turn: the
        // band springing back comes after it (measured: while the crown turned up, every
        // frame went up) and must not cost anything.
        if t.interacting, overscroll < t.last, t.crown > 0, !isRefreshing {
            t.crown = max(0, t.crown + overscroll - t.last)
            if overscroll <= 2, t.sprung == nil { t.sprung = Date() }
        }
        t.last = overscroll
        guard !isRefreshing else { return }
        // With the finger up, only accumulated crown travel may act: a raw overscroll
        // there is momentum, and momentum is not a pull (the "scroll fast to the top
        // refreshes by itself" report).
        if !t.interacting, t.crown < Self.crownThreshold {
            pull.reset()
            return
        }

        // Began below the top (or right after arriving there): this may be the crown running into
        // the top, which must not refresh. A finger is only certain past `onlyFinger`; until
        // then the rim follows without arming, instead of closing all at once there.
        if t.interacting, !t.fromTop, t.crown == 0 {
            pull.set(max(0, overscroll - 20) / 20)
            return
        }

        // The crown, or a finger that has not gone further than a crown turn can: the travel adds up over turns. The
        // refresh starts when the turn ends (`phaseChanged`); until then it can be turned back.
        let progress = min(1, t.crown / Self.crownThreshold)
        if progress >= 1 { setReady(true) } else if progress < Self.reopens { setReady(false) }
        pull.set(t.ready ? 1 : progress)
        if t.ready, !t.interacting { fire() }
    }

    private func scheduleCrownIdle() {
        idleTask?.cancel()
        guard tracker.crown > 0 else { return }
        idleTask = Task {
            try? await Task.sleep(nanoseconds: Self.crownIdle)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !isRefreshing, !tracker.fired else { return }
                tracker.crown = 0
                pull.reset()
            }
        }
    }

    #if DEBUG
    /// UI tests can only drag in one straight line and turn the crown one way per turn:
    /// `-PerchPullDemo release|cancel` plays a finger that goes up and down on a pushed list
    /// and lets go past or before the end, `crown|crownback` the same with two crown turns.
    private func playPull() async {
        guard isPushedList, let how = UserDefaults.standard.string(forKey: "PerchPullDemo") else { return }
        try? await Task.sleep(for: .seconds(3))
        guard !Task.isCancelled else { return }
        func move(_ stops: [CGFloat], steps: Int = 27) async {
            for (from, to) in zip(stops, stops.dropFirst()) {
                for step in 1...steps {
                    let t = CGFloat(step) / CGFloat(steps)
                    update(from + (to - from) * (0.5 - 0.5 * cos(t * .pi)))
                    try? await Task.sleep(for: .milliseconds(16))
                }
            }
        }
        if how.hasPrefix("crown") {
            phaseChanged(.interacting)
            await move([0, 20, 5, 26])
            phaseChanged(.decelerating)
            await move([26, 0], steps: 12)
            phaseChanged(.idle)
            try? await Task.sleep(for: .milliseconds(400))
            phaseChanged(.interacting)
            await move(how == "crown" ? [0, 16, 6, 20] : [0, 16, -40])
            phaseChanged(.decelerating)
            phaseChanged(.idle)
            return
        }
        phaseChanged(.interacting)
        await move([0, 28, 8, 34, 4, 41, 33, 41, 14, how == "cancel" ? 22 : 42])
        phaseChanged(.decelerating)
        update(0)
        phaseChanged(.idle)
    }
    #endif

    private func setReady(_ ready: Bool) {
        guard tracker.ready != ready else { return }
        tracker.ready = ready
        if ready { Haptics.click() }
    }

    private func fire() {
        #if DEBUG
        PerchTrace.fires += 1
        PerchTrace.refresh += " FIRE(ok:\(!isRefreshing && !tracker.fired))"
        #endif
        guard !isRefreshing, !tracker.fired else { return }
        idleTask?.cancel()
        tracker.fired = true
        tracker.crown = 0
        tracker.last = 0
        setReady(false)
        pull.fire()
        Task { await action() }
    }
}

/// One list's hand on the rim. Every list of a layer shares the same rim, and a feed that
/// is off screen resets its pull too (its refresh ended): only the list that is being
/// pulled may change what is drawn.
final class PullState {
    weak var rim: RimPull?
    private let id = UUID()

    func set(_ progress: CGFloat) { rim?.set(progress, by: id) }
    func reset() { rim?.cancel(by: id) }
    func fire() { rim?.fire(by: id) }
}

/// How much of a pull the rim shows. Observed by `PullRim` only.
final class RimPull: ObservableObject {
    /// 0…1 of a full pull.
    @Published private(set) var progress: CGFloat = 0
    /// The refresh started: the full rim fades into the running light.
    @Published private(set) var fired = false
    private var owner: UUID?

    /// A frame-by-frame value: publish only visible changes.
    func set(_ value: CGFloat, by id: UUID) {
        let value = min(1, max(0, value))
        guard !fired, owner == id || value > 0.02 else { return }
        owner = id
        if abs(value - progress) > 0.004 || (value == 0 && progress != 0) || (value == 1 && progress != 1) { progress = value }
    }

    func cancel(by id: UUID) {
        guard owner == id, !fired else { return }
        owner = nil
        if progress != 0 { progress = 0 }
    }

    func fire(by id: UUID) {
        guard !fired else { return }
        owner = id
        progress = 1
        fired = true
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            // Emptied while it is invisible, shown again after that: together they flashed.
            progress = 0
            try? await Task.sleep(for: .milliseconds(50))
            owner = nil
            fired = false
        }
    }
}

/// The pull, drawn on the rim of the screen: it fills in the chosen colour from the top down
/// both sides, and the two bright ends meet at the bottom when letting go refreshes.
struct PullRim: View {
    @ObservedObject var pull: RimPull
    @AppStorage(PerchSettings.accent) private var accentRaw = AccentChoice.blue.rawValue

    var body: some View {
        let color = (AccentChoice(rawValue: accentRaw) ?? .blue).color
        ZStack {
            half(color)
            half(color).scaleEffect(x: -1)
        }
        // Given up: it runs back up to the top and fades on the way.
        .opacity(min(1, pull.progress * 5) * (0.55 + 0.45 * pull.progress))
        // A spring keeps its speed when the target moves: a finger going up and down bends
        // the motion, where a fixed-length animation started again on every frame.
        // Not when it is emptied after a refresh began: that happens out of sight.
        .animation(pull.fired && pull.progress == 0 ? nil : .interactiveSpring(response: pull.progress == 0 ? 0.3 : 0.16, dampingFraction: 1),
                   value: pull.progress)
        .opacity(pull.fired ? 0 : 1)
        .animation(.easeOut(duration: 0.35), value: pull.fired)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func half(_ color: Color) -> some View {
        ZStack {
            color
                .mask { GlowShape() }
                // Wide enough for the whole glow; only its length matters.
                .mask { HalfRim().trim(from: 0, to: pull.progress).stroke(lineWidth: 40) }
            HalfRim()
                .trim(from: max(0, pull.progress - 0.07), to: pull.progress)
                .stroke(.white, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .blur(radius: 1.5)
                // The running light takes over from here (`EdgeGlow` starts at the bottom):
                // gone before it moves on, or a white smear stays behind.
                .opacity(pull.fired ? 0 : 1)
                .animation(pull.fired ? .easeOut(duration: 0.15).delay(0.1) : nil, value: pull.fired)
        }
    }
}

/// The right half of the display's edge, from the middle of the top to the middle of the
/// bottom: a `RoundedRectangle` does not say where its path begins.
private struct HalfRim: Shape {
    func path(in rect: CGRect) -> Path {
        let r = min(DisplayShape.cornerRadius, rect.width / 2, rect.height / 2)
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY),
                 tangent2End: CGPoint(x: rect.maxX, y: rect.midY), radius: r)
        p.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.maxY),
                 tangent2End: CGPoint(x: rect.midX, y: rect.maxY), radius: r)
        p.addLine(to: CGPoint(x: rect.midX, y: rect.maxY))
        return p
    }
}

/// What the pill at the bottom edge says: a refresh under way, then its result, or word
/// about a tap. One per layer of the screen, like the rim (`LoadingGlow`).
final class StatusLine: ObservableObject {
    enum Message: Equatable {
        case refreshing, news(Int), nothingNew, offline, failed
        /// A tap: X refused it, or it waits for a connection.
        case refused(String), willSend
    }
    @Published private(set) var message: Message?
    private var owner: UUID?
    private var hide: Task<Void, Never>?
    /// Said while a refresh was running.
    private var held: Message?

    static var appear: Animation { .spring(response: 0.32, dampingFraction: 0.86) }

    func begin(by id: UUID) {
        hide?.cancel()
        owner = id
        withAnimation(Self.appear) { message = .refreshing }
    }

    /// nil: ended without a result (cancelled, or the screen is gone).
    func end(_ result: Message?, by id: UUID) {
        guard owner == id else { return }
        owner = nil
        // A tap that X refused, or that waits, matters more than "up to date".
        if let held {
            self.held = nil
            show(held, for: 2)
            return
        }
        guard let result else {
            withAnimation(.easeOut(duration: 0.25)) { message = nil }
            return
        }
        show(result, for: 1.4)
    }

    func say(_ message: Message) {
        // A refresh that is still running has its say when it ends.
        guard owner == nil else { held = message; return }
        show(message, for: 2)
    }

    func say(_ notice: PostStateStore.Notice) {
        switch notice {
        case .refused(let what): say(Message.refused(what))
        case .willSend: say(Message.willSend)
        }
    }

    private func show(_ new: Message, for seconds: Double) {
        hide?.cancel()
        withAnimation(Self.appear) { message = new }
        hide = Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.25)) { self.message = nil }
        }
    }
}

struct RefreshStatus: View {
    @ObservedObject var status: StatusLine
    @AppStorage(PerchSettings.accent) private var accentRaw = AccentChoice.blue.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: .bottom) {
            if let message = status.message {
                pill(message)
                    .transition(reduceMotion ? .opacity
                        : .asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
            }
        }
        // At the edge of the display, not above the safe area: there it lay on the post.
        .padding(.bottom, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private func pill(_ message: StatusLine.Message) -> some View {
        HStack(spacing: 4) {
            switch message {
            case .refreshing:
                Text("Refreshing")
            case .news(let n):
                Text("\(n)").foregroundStyle((AccentChoice(rawValue: accentRaw) ?? .blue).color)
                Text("new")
            case .nothingNew:
                Text("Nothing new")
            case .offline:
                icon("wifi.slash")
                Text("Offline")
            case .failed:
                icon("exclamationmark.triangle.fill")
                Text("Couldn't update")
            case .refused(let what):
                icon("exclamationmark.triangle.fill")
                Text("\(what) refused by X")
            case .willSend:
                icon("clock")
                Text("Will send later")
            }
        }
        .font(.system(size: 11, weight: .semibold))
        .lineLimit(1)
        .foregroundStyle(.white.opacity(0.92))
        .padding(.horizontal, 9)
        .frame(height: 20)
        .glassPlatter(Capsule(), interactive: false)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("status.pill")
    }

    private func icon(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: 9, weight: .bold)).foregroundStyle(.orange)
    }
}

/// Mutable box so per-frame tracker state does not invalidate SwiftUI views.
private final class OverscrollTracker {
    var last: CGFloat = 0
    /// Accumulated crown rubber-band travel at the top.
    var crown: CGFloat = 0
    /// Past the threshold: the release (phase leaving `.interacting`) refreshes.
    var ready = false
    /// The list is being moved, by a finger or the crown.
    var interacting = false
    /// This movement is a finger's.
    var finger = false
    /// The most travel of this turn, when it was reached, and when the band was back at rest.
    var peak: CGFloat = 0
    var peakAt = Date.distantPast
    var sprung: Date?
    /// A refresh was fired from this pull: ignore the spring-back frames.
    var fired = false
    /// The list is coasting after a finger release (momentum). Never a pull.
    var decelerating = false
    /// This interaction began with the list resting at the top.
    var fromTop = false
    /// The list is down in the feed, not just dipping below the top.
    var below = false
    /// When the list last came up to the top.
    var arrived = Date.distantPast
}

extension View {
    func pullToRefresh(isRefreshing: Bool, isPushedList: Bool = true,
                       action: @escaping () async -> Void) -> some View {
        modifier(PullToRefresh(isRefreshing: isRefreshing, isPushedList: isPushedList, action: action))
    }
}
