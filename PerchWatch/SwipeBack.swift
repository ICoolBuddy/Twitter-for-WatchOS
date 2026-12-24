import SwiftUI

/// iOS-like "swipe right to go back", but forgiving: the drag may start anywhere
/// on the screen (middle included), not only at the very left edge. Only clearly
/// horizontal drags count (3:1), so a diagonal scroll flick never turns into one.
///
/// The live offset is a `GestureState` (the whole pushed screen — a ScrollView and
/// its LazyVStack — is offset every frame, so writing `@State` per frame added a
/// layout pass on top of the gesture); `offsetX` is only the settled value used to
/// animate a cancelled swipe back.
///
/// The edge counts too. watchOS's own interactive pop is disabled by hiding the
/// system back button (which we replaced with a touch-down control that works while
/// a list decelerates), so there is no second pop to race here any more — the same
/// drag now covers the edge and the middle.
///
/// Guarded against the black-screen pop seen on the Watch:
/// - one dismiss per appearance (a second `dismiss()` during the pop animation
///   could hit the screen underneath);
/// - the content offset is reset whenever the screen (re)appears or a pop does
///   not happen, so it can never stay shifted with black beside it.
struct SwipeBack: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    /// Set by `RouteView` on pushed screens: pops by state. Sheets have none and
    /// fall back to `dismiss()`.
    @Environment(\.popScreen) private var popScreen
    var enabled = true

    /// The settled offset (0 except for the frame that starts a settle animation).
    @State private var offsetX: CGFloat = 0
    @State private var popping = false
    /// The live drag: a gesture state, so the frame-by-frame movement does not
    /// write `@State` (and re-lay out the screen through a transaction) each frame.
    @GestureState private var dragDX: CGFloat = 0
    /// Live while the drag is; reset by SwiftUI on end *or cancel* (see `onChange`).
    @GestureState private var dragLive = false

    func body(content: Content) -> some View {
        content
            // One or the other, never the sum: at the end of a swipe both are set for a moment,
            // and twice the distance threw the page off the screen at once. The pop then ran
            // over black (recorded with SHOT12, 2026-12-24).
            .offset(x: dragLive ? dragDX : offsetX)
            .simultaneousGesture(
                DragGesture(minimumDistance: Self.recognised)
                    .updating($dragLive) { _, live, _ in live = true }
                    .updating($dragDX) { value, state, _ in
                        let dx = value.translation.width
                        let dy = abs(value.translation.height)
                        // Follow the finger in BOTH directions for any roughly
                        // horizontal drag (a loose 0.8 rule), so dragging back left
                        // returns the screen instead of freezing half-shifted. A
                        // vertical scroll still never moves the screen.
                        if dx > 0, dx > dy * 0.8, !SwipeGuard.isSliding { state = Self.shift(dx) } else { state = 0 }
                    }
                    .onChanged { value in
                        // Guard the taps under the finger while a horizontal swipe is on.
                        if horizontal(value) != nil { SwipeGuard.begin() } else { SwipeGuard.end() }
                    }
                    .onEnded { value in
                        SwipeGuard.end()
                        let dx = horizontal(value) ?? 0
                        let go = dx > 55
                        if go {
                            // A pushed screen pops by state: one mutation, so it cannot
                            // race the system's own pop. The pop animates the screen
                            // away from where the finger left it; snapping back to rest
                            // first read as a bounce.
                            offsetX = Self.shift(dx)
                            popping = true
                            if let pop = popScreen {
                                switch Self.variant {
                                case "still": offsetX = 0; pop()                       // no offset at all when it pops
                                case "animated": withAnimation(.easeOut(duration: 0.3)) { pop() }
                                case "nextturn": DispatchQueue.main.async { pop() }    // after the gesture has ended
                                default: pop()
                                }
                                // If the pop did not go through, never leave the screen
                                // shifted with black beside it.
                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { settle() }
                            } else {
                                // A sheet's dismissal does not carry the offset.
                                withAnimation(.easeOut(duration: 0.12)) { offsetX = 0 }
                                dismiss()
                            }
                        } else if dx > 0 {
                            offsetX = Self.shift(dx)
                            withAnimation(.easeOut(duration: 0.2)) { offsetX = 0 }
                        } else {
                            settle()
                        }
                    }
            )
            .onChange(of: dragLive) { _, live in
                // Cancelled without `onEnded` (wrist down…): release taps, settle back.
                guard !live else { return }
                DispatchQueue.main.async {
                    SwipeGuard.end()
                    // DIAGNOSTIC: "current" pulls the page back while it pops.
                    if Self.variant == "current" || !popping { settle() }
                }
            }
            .onAppear { offsetX = 0; popping = false }
            .onDisappear { offsetX = 0 }
    }

    /// The drag as a rightward offset, or nil when it is not a clear horizontal swipe.
    private func horizontal(_ value: DragGesture.Value) -> CGFloat? {
        guard enabled, !SwipeGuard.isSliding else { return nil }
        let dx = value.translation.width
        guard dx > 25, dx > abs(value.translation.height) * 3 else { return nil }
        return dx
    }

    /// How far the page moves for a finger that moved `dx`: from zero once the drag is
    /// recognised (it used to start with a jump of 25 pt), and all the way (it used to stop
    /// dead at 140 pt while a fast finger went on).
    private static func shift(_ dx: CGFloat) -> CGFloat { max(0, dx - recognised) }
    private static let recognised: CGFloat = 25
    private static let variant = UserDefaults.standard.string(forKey: "PerchSwipe") ?? "current"

    private func settle() {
        guard offsetX != 0 else { return }
        withAnimation(.easeOut(duration: 0.2)) { offsetX = 0 }
    }
}

extension View {
    func swipeBack(enabled: Bool = true) -> some View {
        modifier(SwipeBack(enabled: enabled))
    }
}

/// For a slider on a page with `swipeBack()`: dragging it must not close the page.
private struct OwnsSidewaysDrags: ViewModifier {
    /// A gesture state, so a cancelled drag lets go too.
    @GestureState private var dragging = false

    func body(content: Content) -> some View {
        content
            // Recognised well before the page's own 25 pt.
            .simultaneousGesture(DragGesture(minimumDistance: 5).updating($dragging) { _, state, _ in
                state = true
                SwipeGuard.slide(true)
            })
            .onChange(of: dragging) { _, on in if !on { SwipeGuard.slide(false) } }
            .onDisappear { SwipeGuard.slide(false) }
    }
}

extension View {
    func ownsSidewaysDrags() -> some View { modifier(OwnsSidewaysDrags()) }
}
