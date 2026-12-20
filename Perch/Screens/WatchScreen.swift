import SwiftUI
import XKit

/// The reason Perch exists: the real link with the Watch, what the Watch can do, the
/// complication, and the repair path when the two are out of step.
struct WatchScreen: View {
    @EnvironmentObject private var sync: PhoneSync
    @State private var confirmReset = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                WatchLinkHero(link: sync.linkState, sentAt: sync.lastSent, confirmedAt: sync.lastAckAt) {
                    watchAction()
                }
                WatchFeaturesCard()
                WatchComplicationCard()
                WatchResetCard { confirmReset = true }
            }
            .padding(.horizontal, Theme.margin)
            .padding(.vertical, 12)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("Watch")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { sync.refreshLinkState() }
        .confirmationDialog("Start over with the Watch?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Start over", role: .destructive) { sync.resetSync() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your accounts and settings are sent to the Watch again, and the Watch accepts them even if it thinks it already has something newer. Nothing is removed from either device.")
        }
    }

    private func watchAction() {
        switch sync.linkState {
        case .waiting:
            sync.syncNow()
        case .noWatch, .appNotInstalled:
            // Pairing and installing happen in the Watch app; this re-reads the result.
            sync.refreshLinkState()
        case .unsupported, .upToDate:
            break
        }
    }
}

/// The drawn Watch, the state in plain words and the one fitting action.
private struct WatchLinkHero: View {
    let link: WatchLinkState
    let sentAt: Date?
    let confirmedAt: Date?
    let action: () -> Void

    var body: some View {
        Card {
            VStack(spacing: 14) {
                WatchIllustration(mood: mood)
                VStack(spacing: 6) {
                    Text(title)
                        .font(.title2.weight(.bold))
                        .multilineTextAlignment(.center)
                    Text(detail)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                if let actionTitle {
                    Button(actionTitle, action: action)
                        .buttonStyle(.perchPrimary)
                }
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var mood: BirdView.Mood {
        switch link {
        case .unsupported, .noWatch: return .asleep
        case .appNotInstalled: return .puzzled
        case .waiting, .upToDate: return .happy
        }
    }

    private var title: String {
        switch link {
        case .unsupported: return "No Apple Watch on this device"
        case .noWatch: return "No Watch yet"
        case .appNotInstalled: return "Perch isn't on your Watch"
        case .waiting: return "Waiting for your Watch"
        case .upToDate: return "Your Watch is up to date"
        }
    }

    private var detail: String {
        switch link {
        case .unsupported:
            return "Perch on the Watch needs an iPhone paired with an Apple Watch. Perch still works on this iPhone."
        case .noWatch:
            return "Pair an Apple Watch with the Watch app on your iPhone, then install Perch from the Watch app."
        case .appNotInstalled:
            return "Open the Watch app on your iPhone, scroll to Perch and tap Install. Your account appears on the Watch by itself after that."
        case .waiting:
            if let sentAt {
                return "Sent to your Watch \(RelativeTime.short(sentAt)) ago. Open Perch on the Watch to finish the link."
            }
            return "Your account and settings are sent as soon as the Watch is nearby."
        case .upToDate:
            if let confirmedAt {
                return "The Watch confirmed your accounts and settings \(RelativeTime.short(confirmedAt)) ago."
            }
            return "The Watch has your accounts and settings."
        }
    }

    private var actionTitle: String? {
        switch link {
        case .waiting: return "Send to the Watch"
        case .noWatch, .appNotInstalled: return "Check again"
        case .unsupported, .upToDate: return nil
        }
    }
}

/// A drawn Apple Watch with the bird on its face. Decorative: the title under it says
/// what the state is.
private struct WatchIllustration: View {
    let mood: BirdView.Mood

    var body: some View {
        VStack(spacing: 0) {
            band
            ZStack {
                RoundedRectangle(cornerRadius: 32, style: .continuous)
                    .fill(Color(red: 0.16, green: 0.17, blue: 0.20))
                RoundedRectangle(cornerRadius: 25, style: .continuous)
                    .fill(Theme.skyGradient)
                    .padding(8)
                BirdView(mood: mood, showsBranch: false)
                    .frame(width: 78, height: 78)
            }
            .frame(width: 138, height: 164)
            .overlay(alignment: .trailing) {
                Capsule()
                    .fill(Color(red: 0.30, green: 0.31, blue: 0.34))
                    .frame(width: 6, height: 30)
                    .offset(x: 4)
            }
            band
        }
        .accessibilityHidden(true)
    }

    private var band: some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.primary.opacity(0.18))
            .frame(width: 86, height: 30)
    }
}

/// What Perch on the Watch actually shows and does.
private struct WatchFeaturesCard: View {
    private struct Feature: Identifiable {
        let title: String
        let icon: String
        let detail: String
        var id: String { title }
    }

    private static let features: [Feature] = [
        Feature(title: "For You and Following", icon: "house",
                detail: "Your timelines, ready to read even when the Watch is offline."),
        Feature(title: "Posts and replies", icon: "bubble",
                detail: "Open threads, like, repost, bookmark and reply."),
        Feature(title: "New posts", icon: "square.and.pencil",
                detail: "Write a post from the Watch with dictation or scribble."),
        Feature(title: "Notifications and search", icon: "bell",
                detail: "See what happened and look up people and posts."),
        Feature(title: "Likes and bookmarks", icon: "heart",
                detail: "Posts you liked or kept, plus media saved to the Watch."),
        Feature(title: "A complication", icon: "applewatch",
                detail: "Your unread count and newest post on the watch face."),
    ]

    var body: some View {
        Card {
            Text("What the Watch can do").font(.headline)
            ForEach(Self.features) { feature in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: feature.icon)
                        .foregroundStyle(Theme.accent)
                        .frame(width: 24)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(feature.title).font(.subheadline.weight(.semibold))
                        Text(feature.detail).font(.footnote).foregroundStyle(.secondary)
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct WatchComplicationCard: View {
    var body: some View {
        Card {
            Text("Put Perch on your watch face").font(.headline)
            ComplicationStep(number: 1, text: "Touch and hold the watch face, then tap Edit.")
            ComplicationStep(number: 2, text: "Swipe left to the last page, where the complications are.")
            ComplicationStep(number: 3, text: "Tap a slot, choose Perch, then press the Digital Crown to save.")
            Text("The complication shows your unread count and the newest post. If you installed Perch with a free Apple developer account, the complication may not be available; the Watch app still works.")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
    }
}

private struct ComplicationStep: View {
    let number: Int
    let text: String

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text("\(number)")
                .font(.footnote.weight(.bold))
                .foregroundStyle(Theme.accent)
                .frame(width: 22, height: 22)
                .background(Theme.accent.opacity(0.15), in: Circle())
                .accessibilityHidden(true)
            Text(text).font(.subheadline)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Step \(number). \(text)")
    }
}

private struct WatchResetCard: View {
    let onReset: () -> Void

    var body: some View {
        Card {
            Text("Watch out of step?").font(.headline)
            Text("Use this if the Watch shows an old account or keeps asking you to log in. Perch sends your accounts and settings again and makes the Watch accept them, even if it thinks it already has something newer.")
                .font(.footnote)
                .foregroundStyle(.secondary)
            Button("Start over with the Watch", action: onReset)
                .buttonStyle(.perchSecondary)
        }
    }
}
