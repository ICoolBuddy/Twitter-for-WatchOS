import SwiftUI
import XKit

/// Welcome screen shown while no account is stored: what Perch is for, the one way in,
/// and the quiet details for anyone who wants them.
struct OnboardingView: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var router: AppRouter
    @State private var showOtherWays = false
    @State private var showPaste = false
    @State private var showPrivacy = false

    var body: some View {
        ZStack {
            Theme.skyGradient.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 24) {
                    BirdView(mood: .happy)
                        .frame(width: 170, height: 170)
                        .padding(.top, 28)
                    heading
                    valueRows
                    actions
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 32)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
        }
        .sheet(isPresented: $showPrivacy) { PrivacyExplanationView() }
        .sheet(isPresented: $showPaste) {
            NavigationStack {
                ManualLoginView { creds in await app.login(creds).message }
            }
        }
    }

    private var heading: some View {
        VStack(spacing: 10) {
            Text("X on your wrist")
                .font(.largeTitle.weight(.bold))
                .foregroundStyle(.white)
                .multilineTextAlignment(.center)
            Text("Perch puts your X timeline, notifications and posting on your Apple Watch, with this iPhone as the home base.")
                .font(.body)
                .foregroundStyle(.white.opacity(0.9))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var valueRows: some View {
        VStack(alignment: .leading, spacing: 14) {
            valueRow("message.fill", "Read your timeline and notifications on your Watch")
            valueRow("square.and.pencil", "Post, reply, like and bookmark from your wrist")
            valueRow("key.fill", "One login covers this iPhone and your Watch")
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
    }

    private var actions: some View {
        VStack(spacing: 16) {
            Button {
                router.sheet = .login
            } label: {
                Label("Log in with X", systemImage: "person.crop.circle.badge.plus")
            }
            .buttonStyle(.perchPrimaryOnSky)

            otherWays
            privacyLink
        }
    }

    private var otherWays: some View {
        VStack(spacing: 10) {
            Button {
                withAnimation(.snappy) { showOtherWays.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Text("Other ways to log in")
                    Image(systemName: showOtherWays ? "chevron.up" : "chevron.down")
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(minHeight: 44)
            }
            if showOtherWays {
                VStack(spacing: 10) {
                    Text("If the x.com page doesn't work, you can paste a session copied from a browser on a computer.")
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.85))
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        showPaste = true
                    } label: {
                        Text("Paste cookies instead")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 18)
                            .frame(minHeight: 44)
                            .background(.white.opacity(0.18), in: Capsule())
                    }
                }
            }
        }
    }

    private var privacyLink: some View {
        Button {
            showPrivacy = true
        } label: {
            Text("How Perch keeps your login")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white.opacity(0.9))
                .underline()
                .frame(minHeight: 44)
        }
    }

    private func valueRow(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text(text)
                .font(.body)
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

/// The plain answer to "what happens to my login": shown from the welcome screen.
struct PrivacyExplanationView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Perch talks to X directly from this iPhone and your Apple Watch. There is no Perch server in between.")
                }
                Section("Where your login lives") {
                    Text("Your X session is kept in the Keychain on this iPhone and on your Apple Watch. The copy for your Watch is delivered by Apple's Watch Connectivity.")
                }
                Section("What logging out does") {
                    Text("Logging out or removing an account deletes the stored session from this iPhone and your Watch. It does not end your session on x.com.")
                }
                Section("Who makes Perch") {
                    Text("Perch is an independent app, not made by X.")
                }
            }
            .navigationTitle("How Perch keeps your login")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}
