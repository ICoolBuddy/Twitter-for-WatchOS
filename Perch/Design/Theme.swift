import SwiftUI

/// The look of the iPhone app: one flat sky, system text and lists, and the bird from the
/// icon sitting on the edge of whatever matters. No gradients, no cards of our own.
enum Theme {
    /// Pale by day, dark blue by night. Text on it is the normal primary colour.
    static let sky = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.05, green: 0.13, blue: 0.24, alpha: 1)
            : UIColor(red: 0.74, green: 0.88, blue: 0.97, alpha: 1)
    })
    static let accent = Color.accentColor
    /// White words on it are above 4.5:1; on the icon's own sky blue they are 2.9:1.
    static let action = Color(red: 0.04, green: 0.42, blue: 0.74)
    static let beak = Color(red: 1.0, green: 0.690, blue: 0.125)

    static let margin: CGFloat = 20
}

extension View {
    /// The one main action of a screen: the system's tinted glass button (iOS 26+).
    @ViewBuilder func mainAction() -> some View {
        if #available(iOS 26.0, *) {
            buttonStyle(.glassProminent).controlSize(.large).tint(Theme.action)
        } else {
            buttonStyle(.borderedProminent).controlSize(.large).tint(Theme.action)
        }
    }

    /// Every other button that is not a plain list row.
    @ViewBuilder func quietAction() -> some View {
        if #available(iOS 26.0, *) {
            buttonStyle(.glass).tint(.primary)
        } else {
            buttonStyle(.bordered)
        }
    }
}
