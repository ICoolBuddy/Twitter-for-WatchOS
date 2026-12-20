import SwiftUI
import WatchKit
import XKit

/// Pull-to-refresh for watchOS scroll views (watchOS accepts `.refreshable` but
/// draws nothing). Like iOS: pull past the threshold (a stretchy arrow grows down
/// from under the clock into the gap the pull opens, flips up with a haptic when
/// it is far enough) and the refresh starts when you *let go*, not the moment the
/// threshold is crossed.
///
/// The Digital Crown is the primary input on the Watch, so it gets its own path:
/// turning it up at the top rubber-bands a few points per detent, those add up,
/// and the refresh starts as soon as there is enough travel — no "release" wait
/// (watchOS never reports one for the crown) and a much shorter travel than a
/// finger needs. If the crown stops short, the arrow clears itself after a moment
/// instead of sitting on screen until the next scroll.
///
/// The indicator lives at the very top, in the empty space the pull opens (not a
/// floating pill in the middle of the screen), and is removed the moment a
/// refresh ends; only a short "Updated" line stays.
struct PullToRefresh: ViewModifier {
    let isRefreshing: Bool
    /// The last refresh failed: the line says so instead of "Updated".
    var failed = false
    /// Off for screens that show their own fetch status: the spinner stays, the
    /// status text is skipped.
    var showsIndicator = true
    let action: () async -> Void

    /// A full finger pull (points of overscroll).
    static let threshold: CGFloat = 44
    /// Crown rubber-band travel that counts as a full pull, added up over turns that
    /// began at the top. Half a turn stretches the list about 27 points (measured in
    /// the simulator), so this is one firm turn or two light ones.
    static let crownThreshold: CGFloat = 36
    /// A crown turn counts only once the list has been at the top this long: spinning
    /// up the feed and running into the top is not a pull.
    static let arrivalPause: TimeInterval = 0.4
    /// The crown's rubber band unwinds by itself; if it stops short of the
    /// threshold, forget the partial pull instead of leaving the arrow up.
    static let crownIdle: UInt64 = 900_000_000
    /// After this much quiet the crown travel itself is dropped (not just the arrow):
    /// a few leftover points must not turn a later nudge into a refresh. Longer than the
    /// gap between two turns (the UI tests need ~6 s for one).
    static let crownDecay: UInt64 = 8_000_000_000

    @State private var tracker = OverscrollTracker()
    @State private var pull = PullState()
    @State private var idleTask: Task<Void, Never>?
    @State private var decayTask: Task<Void, Never>?

    func body(content: Content) -> some View {
        content
            .overlay(alignment: .top) {
                PullIndicator(state: pull, isRefreshing: isRefreshing)
                    .allowsHitTesting(false)
            }
            // The status the owner liked: a flat black pill at the bottom edge.
            .overlay(alignment: .bottom) {
                if showsIndicator {
                    RefreshStatus(isRefreshing: isRefreshing, failed: failed)
                        .padding(.bottom, 4)
                        .allowsHitTesting(false)
                }
            }
            .onScrollGeometryChange(for: CGSize.self) { geo in
                // width: overscroll (positive while dragged down past the top);
                // height: the top inset, where the toolbar and clock are.
                CGSize(width: -(geo.contentOffset.y + geo.contentInsets.top),
                       height: geo.contentInsets.top)
            } action: { _, g in
                pull.topInset = g.height
                update(g.width)
            }
            .onScrollPhaseChange { _, phase in
                #if DEBUG
                PerchTrace.phase(phase)
                #endif
                // watchOS reports a finger and the crown with the same phases (traced:
                // interacting, decelerating, animating, idle), so what counts is where
                // the movement began, not what made it.
                if phase == .interacting, !tracker.interacting {
                    tracker.fromTop = !tracker.below && tracker.last >= -20
                        && Date().timeIntervalSince(tracker.arrived) > Self.arrivalPause
                }
                tracker.interacting = phase == .interacting
                // Do NOT zero the crown travel here: watchOS reports a crown turn as
                // `.interacting` too, and this reset (once per turn) is why ten turns
                // never added up (trace: 271 pt seen, counter stuck at 4).
                // Released (finger up) while the arrow pointed up: a real pull.
                if phase != .interacting, tracker.ready { fire() }
                // Momentum is not a pull. A fast flick to the top rubber-bands tens of
                // points while the finger is up; those frames used to count as crown
                // travel and fired a refresh on their own.
                tracker.decelerating = phase == .decelerating
                if tracker.decelerating {
                    tracker.ready = false
                    if tracker.fromTop {
                        // The band unwinding after a turn: the travel waits for the next
                        // turn. Zeroing it here is why only one hard spin could refresh.
                        pull.set(progress: tracker.crown / Self.crownThreshold, gap: 0)
                        scheduleCrownIdle()
                    } else {
                        tracker.crown = 0
                        pull.reset()
                    }
                }
            }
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
            format: "ph%@ n%d mo%.1f o%.1f l%.1f c%.1f mx%.1f ia%d f%d r%d fires%d acc%d iaf%d rf%d ff%d z%d",
                                    PerchTrace.phases, PerchTrace.updates, Double(PerchTrace.maxOverscroll),
                                    Double(overscroll), Double(t.last),
                                    Double(t.crown),
                                    Double(PerchTrace.maxCrown),
                                    t.interacting ? 1 : 0, t.fired ? 1 : 0,
                                    isRefreshing ? 1 : 0, PerchTrace.fires,
                                    PerchTrace.acc, PerchTrace.iaFrames, PerchTrace.rFrames,
                                    PerchTrace.firedFrames, PerchTrace.zeroed)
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
        if overscroll > 0 {
            // Every point of a movement that began at the top adds up, across crown turns.
            // A frame with no phase at all counts only when it is small: tens of points
            // at once are a fling whose phase has not arrived yet.
            let delta = overscroll - t.last
            if delta > 0, !isRefreshing, t.interacting ? t.fromTop : delta <= 8 {
                t.crown = min(Self.crownThreshold, t.crown + delta)
                scheduleCrownDecay()
                #if DEBUG
                PerchTrace.acc += 1
                #endif
            }
        } else if overscroll < -80 {
            // Clearly scrolled down the feed (half a viewport), not the crown band's
            // own undershoot: the top turns keep adding up across a slow crown.
            t.crown = 0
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

        let finger = max(0, overscroll) / Self.threshold
        let crown = t.crown / Self.crownThreshold
        let progress = min(1, max(finger, crown))
        pull.set(progress: progress, gap: max(0, overscroll))
        if progress >= 1 {
            setReady(true)
            // Finger down: wait for the release (it can still be pushed back).
            // Crown: nothing to release, refresh as soon as the rubber band has
            // unwound (the turn is over), even if watchOS calls it "interacting".
            if !t.interacting || overscroll <= 2 { fire() }
        } else if t.interacting, finger < 0.7, crown < 1 {
            // Pushed back up before letting go: no refresh (the arrow turns back).
            setReady(false)
        } else {
            scheduleCrownIdle()
        }
    }

    /// The crown stopped short of the threshold: hide the arrow now, drop the travel
    /// after a few seconds of quiet.
    private func scheduleCrownIdle() {
        idleTask?.cancel()
        guard tracker.crown > 0 else { return }
        idleTask = Task {
            try? await Task.sleep(nanoseconds: Self.crownIdle)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !isRefreshing, !tracker.fired else { return }
                // Hide the arrow, keep the travel: a crown turn is slow (UI tests:
                // ~6 s apart) and zeroing here meant the pull could never add up.
                pull.reset()
            }
        }
    }

    /// A pull left half-done must not wait forever to trip a later nudge. Restarted on
    /// every accumulation, so slow crown turns never lose their travel.
    private func scheduleCrownDecay() {
        decayTask?.cancel()
        decayTask = Task {
            try? await Task.sleep(nanoseconds: Self.crownDecay)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                guard !isRefreshing, !tracker.fired else { return }
                tracker.crown = 0
                pull.reset()
                #if DEBUG
                PerchTrace.zeroed += 1
                #endif
            }
        }
    }

    private func setReady(_ ready: Bool) {
        guard tracker.ready != ready else { return }
        tracker.ready = ready
        if ready { Haptics.click() }
        pull.ready = ready          // `PullIndicator` animates it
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
        pull.reset()
        Task { await action() }
    }
}

/// What the indicator draws; the only observable part of the pull.
final class PullState: ObservableObject {
    /// 0…1 of a full pull.
    @Published private(set) var progress: CGFloat = 0
    /// Points the list is pulled down (the empty space above the first post).
    @Published private(set) var gap: CGFloat = 0
    /// Past the threshold: letting go refreshes.
    @Published var ready = false
    var topInset: CGFloat = 0

    /// A frame-by-frame value: publish only visible changes.
    func set(progress value: CGFloat, gap: CGFloat) {
        if abs(value - progress) > 0.02 || (value == 0 && progress != 0) || (value == 1 && progress != 1) {
            progress = value
        }
        if abs(gap - self.gap) > 0.5 || (gap == 0 && self.gap != 0) {
            self.gap = gap
        }
    }

    func reset() {
        progress = 0
        gap = 0
        ready = false
    }
}

/// The pull indicator. Everything is anchored to the CONTENT TOP, not the screen:
/// the overlay's coordinate space starts there (the nav bar/clock are the
/// `contentInsets` above it), so adding the inset again put the old arrow a full
/// inset down — mid-screen.
///
/// - while pulling, the glyph rides the content top 1:1 with the gap (plus a shaft
///   that grows), so it is always in the empty space the pull opens;
/// - a crown turn opens almost no gap, so it gets a thin tick that grows instead
///   of an arrow floating over the rows;
/// - while refreshing the gap is gone, and the spinner takes a fixed slot in the
///   chrome band (below the clock, above the tabs).
private struct PullIndicator: View {
    @ObservedObject var state: PullState
    let isRefreshing: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let box: CGFloat = 30      // constant: no layout churn per frame
    private static let clock: CGFloat = 26    // the time glyph in the chrome band

    var body: some View {
        glyph
            .frame(width: Self.box, height: Self.box, alignment: .bottom)
            .frame(maxWidth: .infinity)
            .opacity(alpha)
            .offset(y: bottom - Self.box)     // a transform, never padding
            .animation(reduceMotion ? nil : .spring(response: 0.25, dampingFraction: 0.8), value: state.ready)
    }

    /// Glyph bottom edge in the overlay's space (0 = content top at rest).
    private var bottom: CGFloat {
        if isRefreshing {
            // Chrome band, lower half: clear of the clock, above the returning tabs.
            return -min(5, max(2, state.topInset - Self.clock - 15))
        }
        return state.gap >= 12 ? state.gap - 3 : state.gap
    }

    private var alpha: CGFloat {
        if isRefreshing { return 1 }
        if state.gap < 12 { return min(1, state.progress * 3) }
        return min(1, max(0, (state.gap - 2) / 6))
    }

    @ViewBuilder private var glyph: some View {
        if isRefreshing {
            Spinner(size: 15)
        } else if state.gap >= 12 {
            VStack(spacing: 0) {
                Capsule()
                    .fill(Color.white)
                    .frame(width: 3, height: min(12, max(0, state.gap - 20)))
                Image(systemName: "chevron.down")
                    .font(.system(size: 14, weight: .bold))
                    .rotationEffect(.degrees(state.ready ? 180 : 0))
            }
            .foregroundStyle(.white)
        } else if state.progress > 0.02 {
            // The crown: no space is created, so no arrow — a growing underline.
            Capsule()
                .fill(Color.white.opacity(0.85))
                .frame(width: 10 + 24 * min(1, state.progress), height: 2)
        }
    }
}

/// The fetch, said out loud: what is happening and how fast the link is going,
/// then a short "Updated" so the end of a refresh is visible without a jump.
struct RefreshStatus: View {
    var isRefreshing: Bool
    var failed = false

    @State private var finished = false
    /// The outcome of the refresh that just ended, so the tail says the truth.
    @State private var lastFailed = false
    @State private var finishTask: Task<Void, Never>?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var appear: Animation {
        reduceMotion ? .easeOut(duration: 0.2) : .spring(response: 0.32, dampingFraction: 0.86)
    }

    var body: some View {
        // A ZStack (not a bare `if`) so the observer below stays alive while the
        // pill is hidden — otherwise it could never notice the refresh ending.
        ZStack(alignment: .bottom) {
            if isRefreshing || finished {
                pill
                    .transition(reduceMotion ? .opacity
                        : .asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity), removal: .opacity))
            }
        }
        .onChange(of: isRefreshing) { _, refreshing in
            finishTask?.cancel()
            if refreshing {
                withAnimation(appear) { finished = false }
            } else {
                lastFailed = failed
                withAnimation(appear) { finished = true }
                finishTask = Task {
                    try? await Task.sleep(nanoseconds: 1_400_000_000)
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.25)) { finished = false }
                }
            }
        }
    }

    private var pill: some View {
        HStack(spacing: 4) {
            if isRefreshing {
                Text("Refreshing")
                TimelineView(.periodic(from: .now, by: 0.5)) { _ in
                    let rate = TransferMonitor.shared.snapshot().bytesPerSecond
                    // Sub-kilobyte traffic is mostly headers: say nothing.
                    if rate >= 500 {
                        Text("· " + TransferMonitor.formatRate(rate))
                            .foregroundStyle(.white.opacity(0.55))
                    }
                }
            } else if lastFailed {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.orange)
                Text("Couldn't update")
            } else {
                Image(systemName: "checkmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.green)
                Text("Updated")
            }
        }
        .font(.system(size: 11, weight: .medium))
        .foregroundStyle(.white.opacity(0.9))
        .padding(.horizontal, 9)
        .padding(.vertical, 3)
        .glassPlatter(Capsule(), interactive: false)
    }
}

/// A thin white arc that spins (watchOS draws `ProgressView` as a grey disc here).
private struct Spinner: View {
    var size: CGFloat = 13

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            Circle()
                .trim(from: 0.08, to: 0.78)
                .stroke(Color.white, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .frame(width: size, height: size)
                .rotationEffect(.degrees(t.truncatingRemainder(dividingBy: 0.9) / 0.9 * 360))
        }
    }
}

/// Mutable box so per-frame tracker state does not invalidate SwiftUI views.
private final class OverscrollTracker {
    var last: CGFloat = 0
    /// Accumulated crown rubber-band travel at the top.
    var crown: CGFloat = 0
    /// Past the threshold: the release (phase leaving `.interacting`) refreshes.
    var ready = false
    /// A finger is on the scroll view.
    var interacting = false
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
    func pullToRefresh(isRefreshing: Bool, failed: Bool = false, showsIndicator: Bool = true,
                       action: @escaping () async -> Void) -> some View {
        modifier(PullToRefresh(isRefreshing: isRefreshing, failed: failed,
                               showsIndicator: showsIndicator, action: action))
    }
}
