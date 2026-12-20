import SwiftUI
import XKit

/// New post or reply. The draft is saved per account and per reply target, and only
/// removed once X returned the created post.
struct ComposeSheet: View {
    let replyTo: XTweet?

    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var toasts: ToastCenter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var text = ""
    @State private var loadedKey: String?
    @State private var sending = false
    @State private var failure: ComposeFailure?
    @FocusState private var writing: Bool

    private var target: XTweet? { replyTo?.displayed }
    private var targetId: String? { target?.id }
    private var draftKey: String { ComposeDraft.key(account: app.activeAccountId, replyTo: targetId) }
    private var length: Int { PostLength.weightedLength(of: text) }
    private var sendTitle: String { replyTo == nil ? "Post" : "Reply" }
    private var canSend: Bool {
        !sending
            && length <= PostLength.limit
            && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                if let target {
                    replyPreview(target)
                    Divider()
                }
                HStack(alignment: .top, spacing: 8) {
                    if let me = app.activeAccount?.user ?? app.viewer, !typeSize.isAccessibilitySize {
                        Avatar(user: me, size: 36)
                            .padding(.leading, Theme.margin)
                            .padding(.top, 4)
                            .accessibilityHidden(true)
                    }
                    editor
                }
                .padding(.top, 8)
                footer
            }
            .background(Color(.systemBackground))
            .navigationTitle(replyTo == nil ? "New post" : "Reply")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .disabled(sending)
                }
                ToolbarItem(placement: .confirmationAction) { sendButton }
            }
            .interactiveDismissDisabled(sending)
            .task(id: draftKey) {
                let saved = ComposeDraft.load(key: draftKey)
                if text != saved { text = saved }
                loadedKey = draftKey
                writing = true
            }
            .onChange(of: text) { _, newValue in
                // Do not write the previous target's text into the next draft while loading.
                guard loadedKey == draftKey else { return }
                ComposeDraft.save(newValue, key: draftKey)
            }
        }
    }

    private func replyPreview(_ post: XTweet) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Avatar(user: post.author, size: 28)
                AuthorLine(user: post.author, date: post.createdAt, stacked: typeSize.isAccessibilitySize)
            }
            if post.isTombstone {
                Text(post.tombstoneText ?? "This post isn't available.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else if !post.text.isEmpty {
                Text(post.text)
                    .font(.subheadline)
                    .lineLimit(6)
            }
        }
        .padding(.horizontal, Theme.margin)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground))
        .accessibilityElement(children: .combine)
    }

    private var editor: some View {
        ZStack(alignment: .topLeading) {
            TextEditor(text: $text)
                .font(.body)
                .focused($writing)
                .scrollContentBackground(.hidden)
                .background(Color(.systemBackground))
                .disabled(sending)
                .accessibilityLabel(replyTo == nil ? "Post text" : "Reply text")
            if text.isEmpty {
                Text(replyTo == nil ? "Write a post" : "Write a reply")
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
                    .padding(.leading, 5)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.trailing, Theme.margin - 5)
        .padding(.leading, typeSize.isAccessibilitySize ? Theme.margin - 5 : 0)
    }

    /// In the bar, above the keyboard's reach: the sheet's whole height belongs to the text.
    private var sendButton: some View {
        Button {
            Task { await send() }
        } label: {
            if sending {
                ProgressView().accessibilityLabel("Sending")
            } else {
                // The system's disabled label is black on dark grey in dark mode.
                Text(sendTitle).fontWeight(.bold)
                    .foregroundStyle(canSend ? Color.white : Color.secondary)
            }
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(Theme.action)
        .disabled(!canSend)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let failure { failureView(failure) }
            HStack(spacing: 8) {
                Text("Draft saved")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .opacity(text.isEmpty ? 0 : 1)
                    .accessibilityHidden(text.isEmpty)
                Spacer(minLength: 0)
                lengthMeter
            }
        }
        .padding(.horizontal, Theme.margin)
        .padding(.vertical, 10)
    }

    /// X's ring: fills while typing, the number appears when it starts to matter.
    private var lengthMeter: some View {
        let left = PostLength.limit - length
        let color: Color = left < 0 ? .red : left <= 20 ? Theme.amber : Theme.accent
        return HStack(spacing: 8) {
            if left <= 40 {
                Text("\(left)")
                    .font(.footnote.weight(left < 0 ? .semibold : .regular))
                    .monospacedDigit()
                    .foregroundStyle(left < 0 ? Color.red : Color.secondary)
            }
            ZStack {
                Circle().stroke(Color(.tertiarySystemFill), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: min(1, CGFloat(length) / CGFloat(PostLength.limit)))
                    .stroke(color, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 24, height: 24)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Post length")
        .accessibilityValue(left < 0 ? "\(-left) characters over the limit" : "\(length) of \(PostLength.limit)")
    }

    private func failureView(_ failure: ComposeFailure) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(failure.title).font(.subheadline.weight(.semibold))
            Text(failure.message).font(.footnote).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.tertiarySystemFill),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    @MainActor
    private func send() async {
        guard canSend else { return }
        let body = text
        let replyTarget = targetId
        // The request may outlive the sheet: clear exactly the draft that was sent.
        let key = ComposeDraft.key(account: app.activeAccountId, replyTo: replyTarget)
        let client = app.client
        sending = true
        failure = nil
        defer { sending = false }
        do {
            let created = try await client.createTweet(text: body, replyTo: replyTarget)
            guard created != nil else {
                failure = .notConfirmed
                return
            }
            ComposeDraft.clear(key: key)
            loadedKey = nil
            text = ""
            dismiss()
            toasts.show(replyTarget == nil ? "Post sent" : "Reply sent")
        } catch {
            failure = ComposeFailure(XError.from(error))
        }
    }
}

/// Draft text in app-only UserDefaults, keyed by the active account and the reply
/// target (`new` for a new post).
private enum ComposeDraft {
    static func key(account: String?, replyTo: String?) -> String {
        "perch.composeDraft.\(account ?? "none").\(replyTo ?? "new")"
    }

    static func load(key: String) -> String {
        UserDefaults.standard.string(forKey: key) ?? ""
    }

    static func save(_ text: String, key: String) {
        if text.isEmpty {
            UserDefaults.standard.removeObject(forKey: key)
        } else {
            UserDefaults.standard.set(text, forKey: key)
        }
    }

    static func clear(key: String) {
        UserDefaults.standard.removeObject(forKey: key)
    }
}

/// A failed send in plain words. A timeout or unreadable answer is never presented as
/// "not posted", because X may already have created the post.
private struct ComposeFailure {
    let title: String
    let message: String

    static let notConfirmed = ComposeFailure(
        title: "Not confirmed",
        message: "It may have been posted. Check before sending again. Your draft is kept.")

    init(title: String, message: String) {
        self.title = title
        self.message = message
    }

    init(_ error: XError) {
        switch error {
        case .unauthorized, .notLoggedIn:
            title = "You're signed out"
            message = "Log in again to post. Your draft is kept."
        case .rateLimited(let until):
            title = "X needs a short break"
            if let until {
                message = "You've posted a lot in a short time. Try again \(RelativeTime.short(until, future: true)). Your draft is kept."
            } else {
                message = "You've posted a lot in a short time. Try again in a few minutes. Your draft is kept."
            }
        case .network, .server, .decoding:
            title = "Not confirmed"
            message = "It may have been posted. Check before sending again. Your draft is kept."
        case .graphQL(let messages):
            title = "X didn't accept this post"
            message = "\(messages.first ?? "X didn't say why.") Your draft is kept."
        case .accountChanged:
            title = "The account changed"
            message = "Nothing was sent. Your draft is kept."
        default:
            title = "That didn't send"
            message = "X didn't accept the post. Your draft is kept. Try again in a moment."
        }
    }
}
