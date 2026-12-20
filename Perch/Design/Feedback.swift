import SwiftUI
import XKit

// MARK: Toasts

/// Short confirmations ("Post sent"). One at a time; never for errors that need a decision.
@MainActor
final class ToastCenter: ObservableObject {
    struct Toast: Equatable {
        enum Style { case success, info, problem }
        let id = UUID()
        var text: String
        var style: Style
    }

    @Published private(set) var current: Toast?
    private var hide: Task<Void, Never>?

    func show(_ text: String, style: Toast.Style = .success) {
        withAnimation(.snappy) { current = Toast(text: text, style: style) }
        AccessibilityNotification.Announcement(text).post()
        hide?.cancel()
        hide = Task { [weak self] in
            try? await Task.sleep(for: .seconds(style == .problem ? 4 : 2.2))
            guard !Task.isCancelled else { return }
            withAnimation(.snappy) { self?.current = nil }
        }
    }
}

struct ToastView: View {
    let toast: ToastCenter.Toast?

    var body: some View {
        if let toast {
            Label {
                Text(toast.text).foregroundStyle(.primary)
            } icon: {
                Image(systemName: icon(toast.style)).foregroundStyle(color(toast.style))
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.regularMaterial, in: Capsule())
            .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
            .padding(.horizontal, Theme.margin)
            .padding(.top, 8)
            .transition(.move(edge: .top).combined(with: .opacity))
            .id(toast.id)
            .allowsHitTesting(false)
        }
    }

    private func icon(_ s: ToastCenter.Toast.Style) -> String {
        switch s {
        case .success: return "checkmark.circle.fill"
        case .info: return "info.circle.fill"
        case .problem: return "exclamationmark.triangle.fill"
        }
    }

    private func color(_ s: ToastCenter.Toast.Style) -> Color {
        switch s {
        case .success: return .green
        case .info: return Theme.accent
        case .problem: return .orange
        }
    }
}

// MARK: Empty and error states

/// A whole-screen message with the bird: nothing here yet, or something to do.
struct MessageState<Actions: View>: View {
    var mood: BirdView.Mood = .happy
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 14) {
            BirdBadge(mood: mood, size: 112)
            Text(title).font(.title3.weight(.bold)).multilineTextAlignment(.center)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            actions.padding(.top, 4)
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 40)
        .frame(maxWidth: .infinity)
    }
}

extension MessageState where Actions == EmptyView {
    init(mood: BirdView.Mood = .happy, title: String, message: String) {
        self.init(mood: mood, title: title, message: message) { EmptyView() }
    }
}

/// An `XError` in plain words: what happened, and the one thing that helps. No status
/// codes, no "endpoint", no "query ID": those belong to Diagnostics.
struct FriendlyError {
    let title: String
    let message: String
    let action: String?

    init(_ error: XError) {
        switch error.recovery {
        case .relogin:
            title = "You're signed out"
            message = "X ended this session. Log in again to keep reading."
            action = "Log in"
        case .refreshMaterial, .refreshEndpoints:
            title = "Perch needs a quick update"
            message = "X changed something on its side. Perch can usually fix this by itself in a few seconds."
            action = "Fix it"
        case .wait:
            title = "X needs a short break"
            if case .rateLimited(let until?) = error {
                message = "You've loaded a lot in a short time. Try again \(RelativeTime.short(until, future: true))."
            } else {
                message = "You've loaded a lot in a short time. Try again in a few minutes."
            }
            action = nil
        case .retry:
            if case .network = error {
                title = "You're offline"
                message = "Check your connection, then try again."
            } else {
                title = "That didn't load"
                message = "X didn't answer properly. It's usually temporary."
            }
            action = "Try again"
        }
    }
}

/// Error with its one remedy. `compact` sits in a list that still has content.
struct ErrorState: View {
    let error: XError
    var compact = false
    let retry: () async -> Void

    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var router: AppRouter
    @State private var working = false
    @State private var stillFailing = false

    var body: some View {
        let friendly = FriendlyError(error)
        if compact {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(friendly.title).font(.subheadline.weight(.semibold))
                    Text(friendly.message).font(.footnote).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if let action = friendly.action {
                    Button(action, action: run).buttonStyle(.bordered).disabled(working)
                }
            }
            .padding(Theme.margin)
        } else {
            MessageState(mood: .puzzled, title: friendly.title, message: friendly.message) {
                VStack(spacing: 12) {
                    if let action = friendly.action {
                        Button(action: run) {
                            if working { ProgressView().tint(.white) } else { Text(action) }
                        }
                        .buttonStyle(.perchPrimary)
                        .disabled(working)
                    }
                    if stillFailing {
                        Text("Still not working. You, then Settings, then Diagnostics shows the details.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                }
            }
        }
    }

    private func run() {
        if case .relogin = error.recovery { router.sheet = .login; return }
        working = true
        Task {
            defer { working = false }
            do {
                switch error.recovery {
                case .refreshEndpoints: try await app.refreshEndpoints()
                case .refreshMaterial: try await app.refreshMaterial()
                default: break
                }
                stillFailing = false
            } catch {
                stillFailing = true
            }
            await retry()
        }
    }
}
