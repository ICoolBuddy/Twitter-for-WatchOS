import SwiftUI

/// The one look of every button and pill Perch draws itself: the system's Liquid Glass,
/// the same material watchOS and iOS use for their own toolbar buttons. Toolbar buttons
/// and list rows are drawn by the system and need nothing.
///
/// A background and not `.buttonStyle(.glass)`, because the buttons keep `.swipeSafe`
/// (a tap that ends a swipe between pages must not press them).
extension View {
    /// - Parameters:
    ///   - tint: the chosen or main button; nil for a normal one.
    ///   - interactive: false for pills that only tell something.
    @ViewBuilder
    func glassPlatter<S: InsettableShape>(_ shape: S, tint: Color? = nil, interactive: Bool = true) -> some View {
        if #available(watchOS 26.0, iOS 26.0, *) {
            glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
        } else {
            // Pills that only tell something can lie over a bright photo: dark, as before.
            background(tint ?? (interactive ? Color.white.opacity(0.12) : Color.black.opacity(0.6)), in: shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
        }
    }

    /// A full-width button with words ("Retry", "Follow"): apply to the label.
    func glassWideButton(tint: Color? = nil) -> some View {
        font(.system(size: 15, weight: .semibold))
            .foregroundStyle(tint == AccentChoice.current.color ? AccentChoice.current.textColor : .white)
            .frame(maxWidth: .infinity, minHeight: 40)
            .padding(.horizontal, 10)
            .glassPlatter(Capsule(), tint: tint)
            .contentShape(Capsule())
    }

    /// One choice in a row of choices (All / Mentions, Top / Latest / People).
    func glassChip(selected: Bool) -> some View {
        font(.system(size: 13, weight: .semibold))
            .foregroundStyle(selected ? AccentChoice.current.textColor : Color.white.opacity(0.75))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .glassPlatter(Capsule(), tint: selected ? AccentChoice.current.color : nil)
            .frame(minHeight: 36)
            .tallTarget(4)
    }
}

/// A screen's title in the colour chosen in Settings. watchOS draws a plain
/// `navigationTitle` in the app's fixed accent colour and ignores every tint.
struct ScreenTitle: ViewModifier {
    let title: String
    #if os(watchOS)
    @AppStorage(PerchSettings.accent) private var accentRaw = AccentChoice.blue.rawValue

    func body(content: Content) -> some View {
        content.navigationTitle {
            Text(title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle((AccentChoice(rawValue: accentRaw) ?? .blue).color)
        }
    }
    #else
    func body(content: Content) -> some View { content.navigationTitle(title) }
    #endif
}

extension View {
    func screenTitle(_ title: String) -> some View { modifier(ScreenTitle(title: title)) }
}

extension View {
    /// A small capsule that is easy to hit: the finger gets `extra` points above and below
    /// it, the layout stays as it was.
    func tallTarget(_ extra: CGFloat = 8) -> some View {
        padding(.vertical, extra).contentShape(Rectangle()).padding(.vertical, -extra)
    }
}

/// Something in the page itself is loading (the next posts, a profile): a thin arc in the
/// chosen colour. watchOS draws `ProgressView` as a grey disc.
struct LoadingArc: View {
    var size: CGFloat = 18
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var wristDown
    @AppStorage(PerchSettings.accent) private var accentRaw = AccentChoice.blue.rawValue

    var body: some View {
        let color = (AccentChoice(rawValue: accentRaw) ?? .blue).color
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || wristDown)) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9
            Circle()
                .trim(from: 0, to: 0.7)
                .stroke(AngularGradient(colors: [color.opacity(0), color], center: .center,
                                        startAngle: .zero, endAngle: .degrees(252)),
                        style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .frame(width: size, height: size)
                .rotationEffect(.degrees(turn * 360))
        }
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}
