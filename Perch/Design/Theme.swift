import SwiftUI

/// The look of the iPhone app, taken from its icon: a white bird, a blue sky, an amber
/// beak. System text styles and system backgrounds everywhere else, so Dynamic Type,
/// light/dark and Increase Contrast work without special cases.
enum Theme {
    static let accent = Color.accentColor
    static let skyTop = Color(red: 0.114, green: 0.608, blue: 0.941)
    static let skyBottom = Color(red: 0.035, green: 0.227, blue: 0.561)
    static let amber = Color(red: 1.0, green: 0.690, blue: 0.125)
    static let like = Color.pink
    static let repost = Color.green

    static let skyGradient = LinearGradient(colors: [skyTop, skyBottom], startPoint: .top, endPoint: .bottom)

    /// Side margin of every screen.
    static let margin: CGFloat = 16
    static let cardCorner: CGFloat = 20
    static let mediaCorner: CGFloat = 14
    static let avatar: CGFloat = 44
}

/// A raised group of related content on a grouped background.
struct Card<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) { content }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
    }
}

/// The one full-width main action of a screen.
struct PrimaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 52)
            // White on the icon's sky blue is 2.9:1; this deeper blue is above 4.5:1.
            .background(Color(red: 0.04, green: 0.42, blue: 0.74),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(isEnabled ? (configuration.isPressed ? 0.8 : 1) : 0.45)
    }
}

/// The quieter action next to a `PrimaryButtonStyle` one.
struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .multilineTextAlignment(.center)
            .foregroundStyle(.primary)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

extension ButtonStyle where Self == PrimaryButtonStyle {
    static var perchPrimary: PrimaryButtonStyle { PrimaryButtonStyle() }
}
extension ButtonStyle where Self == SecondaryButtonStyle {
    static var perchSecondary: SecondaryButtonStyle { SecondaryButtonStyle() }
}
