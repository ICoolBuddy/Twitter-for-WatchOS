import SwiftUI

/// Placeholder shapes while content is loading, with one light that sweeps over all of them
/// together. The light is computed from the clock, like the rim: the repeat-forever
/// animation used before never moved (measured in the simulator, 2026-12-23).
struct Shimmer<Bars: View>: View {
    /// Nothing is on its way any more: grey, without the light.
    var isStill = false
    @ViewBuilder var bars: Bars

    /// Tracked as state: a `body`-time read of `isLowPowerModeEnabled` would not stop a
    /// shimmer that started before Low Power Mode was turned on.
    @State private var lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var wristDown

    private static var period: Double { 1.4 }

    var body: some View {
        let still = isStill || reduceMotion || lowPower || wristDown
        // The bars give the size and are the stencil; only the light behind them moves.
        bars
            .opacity(0)
            .overlay {
                TimelineView(.animation(minimumInterval: 1.0 / 20, paused: still)) { context in
                    GeometryReader { geo in
                        let width = max(60, geo.size.width * 0.6)
                        let t = context.date.timeIntervalSinceReferenceDate
                            .truncatingRemainder(dividingBy: Self.period) / Self.period
                        ZStack(alignment: .leading) {
                            Color.primary.opacity(0.12)
                            if !still {
                                LinearGradient(colors: [.clear, Color.primary.opacity(0.24), .clear],
                                               startPoint: .leading, endPoint: .trailing)
                                    .frame(width: width)
                                    .offset(x: -width + CGFloat(t) * (geo.size.width + width))
                            }
                        }
                    }
                }
                .mask { bars }
            }
            .accessibilityHidden(true)
            .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)
                .receive(on: RunLoop.main)) { _ in
                lowPower = ProcessInfo.processInfo.isLowPowerModeEnabled
            }
    }
}

/// One shape inside a `Shimmer`.
private struct Bar: View {
    var corner: CGFloat = 4
    var body: some View { RoundedRectangle(cornerRadius: corner, style: .continuous).fill(Color.white) }
}

/// A single placeholder (a picture that is still loading).
struct Skeleton: View {
    var corner: CGFloat = 6
    var isStill = false
    var body: some View { Shimmer(isStill: isStill) { Bar(corner: corner) } }
}

/// Whole-post placeholder: avatar, name/handle lines, text lines and media block. Without a
/// picture it has the shape of a reply.
struct PostBars: View {
    var mediaHeight: CGFloat?

    #if os(iOS)
    /// The same columns as `PostCell`, so nothing jumps when the posts arrive.
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Bar(corner: 22).frame(width: 44, height: 44)
            VStack(alignment: .leading, spacing: 8) {
                Bar().frame(width: 150, height: 14).padding(.top, 2)
                Bar().frame(height: 14)
                Bar().frame(height: 14).padding(.trailing, 46)
                if let mediaHeight { Bar(corner: 14).frame(height: mediaHeight) }
            }
        }
        .padding(.vertical, 12)
    }
    #else
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Bar(corner: 22)
                    .frame(width: Metrics.avatar, height: Metrics.avatar)
                VStack(alignment: .leading, spacing: 5) {
                    Bar().frame(width: 118, height: 13)
                    Bar().frame(width: 76, height: 11)
                }
            }
            Bar().frame(height: 16)
            Bar().frame(height: 16).padding(.trailing, 46)
            if let mediaHeight { Bar(corner: 12).frame(height: mediaHeight) }
        }
        .padding(.vertical, 10)
    }
    #endif
}

struct PostSkeleton: View {
    var mediaHeight: CGFloat? = 150
    var body: some View { Shimmer { PostBars(mediaHeight: mediaHeight) } }
}

/// The shape of one notification: icon, faces, the sentence and the post it is about.
struct NotificationBars: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Bar(corner: 5).frame(width: 17, height: 16)
                Bar(corner: 12).frame(width: 24, height: 24).padding(.leading, 5)
                Bar(corner: 12).frame(width: 24, height: 24)
                Spacer(minLength: 0)
                Bar().frame(width: 22, height: 9)
            }
            Bar().frame(height: 13).padding(.trailing, 24)
            Bar().frame(height: 13).padding(.trailing, 68)
            Bar(corner: 8).frame(height: 44)
        }
        .padding(.vertical, 8)
    }
}

/// The top of a profile: picture, name and handle, Follow, bio.
struct ProfileBars: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Bar(corner: 22).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 6) {
                    Bar().frame(width: 104, height: 14)
                    Bar().frame(width: 72, height: 11)
                }
            }
            Bar(corner: 20).frame(height: 40)
            Bar().frame(height: 13)
            Bar().frame(height: 13).padding(.trailing, 60)
        }
    }
}
