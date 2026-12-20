import SwiftUI
import XKit

/// Short confirmations ("Logged in"). One at a time; never for errors that need a decision.
@MainActor
final class ToastCenter: ObservableObject {
    @Published private(set) var current: String?
    private var hide: Task<Void, Never>?

    func show(_ text: String) {
        withAnimation(.snappy) { current = text }
        AccessibilityNotification.Announcement(text).post()
        hide?.cancel()
        hide = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy) { self?.current = nil }
        }
    }
}

struct ToastView: View {
    let text: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let text {
            platter(Text(text).font(.subheadline.weight(.medium)).padding(.horizontal, 18).padding(.vertical, 12))
                .padding(.top, 8)
                .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                .id(text)
                .allowsHitTesting(false)
        }
    }

    @ViewBuilder private func platter(_ content: some View) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular, in: .capsule)
        } else {
            content.background(.regularMaterial, in: Capsule())
        }
    }
}

/// An `XError` in plain words: what happened, and the one thing that helps. No status
/// codes, no "endpoint", no "query ID": those belong to Debug.
struct FriendlyError {
    let title: String
    let message: String
    let action: String?

    init(_ error: XError) {
        switch error.recovery {
        case .relogin:
            title = "X signed you out"
            message = "Log in again and your Watch follows."
            action = "Log in again"
        case .refreshMaterial, .refreshEndpoints:
            title = "X changed something"
            message = "Perch can usually catch up in a few seconds."
            action = "Catch up"
        case .wait:
            title = "X wants a break"
            message = "Too many requests in a short time. Try again in a few minutes."
            action = nil
        case .retry:
            if case .network = error {
                title = "No connection"
                message = "Perch couldn't reach X to check your account."
            } else {
                title = "X didn't answer"
                message = "That usually passes by itself."
            }
            action = "Try again"
        }
    }
}
