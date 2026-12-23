import SwiftUI
import XKit

/// The whole app once somebody is logged in: how the Watch is doing, the accounts, and
/// three pages for the rare questions.
struct AccountsScreen: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var sync: PhoneSync
    @ObservedObject private var saved = SavedCopyStore.shared
    @State private var removing: XAccount?
    @Binding var sheet: PhoneSheet?
    @State private var working = false
    @State private var path: [Page] = []
    /// Where the accounts' card really begins: the bird stands on it, whatever gap this
    /// iOS version puts above a section.
    @State private var card: CGRect?
    @Environment(\.dynamicTypeSize) private var typeSize
    private let birdSize: CGFloat = 132
    /// How far the cards are from the screen's edge; the header lines up with them.
    private var cardInset: CGFloat { max(0, card?.minX ?? 16) }

    enum Page: String, Hashable { case saved, face, privacy, help, debug }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                Section {
                    header
                        .listRowInsets(EdgeInsets())
                        .listRowBackground(Color.clear)
                        .listRowSeparator(.hidden)
                }
                // The bird's feet touch the list: no gap between the two.
                .listSectionSpacing(0)
                .modifier(FullWidthSection())

                Section {
                    ForEach(app.accounts) { account in
                        let first = account.id == app.accounts.first?.id
                        row(account)
                            .listRowBackground(
                                Color(.secondarySystemGroupedBackground)
                                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: {
                                        if first { card = $0 }
                                    })
                    }
                    Menu {
                        Button("Log in with X") { sheet = .login }
                        Button("Paste cookies") { sheet = .paste }
                    } label: {
                        Text("Add account").frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .listSectionSpacing(28)

                Section {
                    NavigationLink(value: Page.saved) {
                        LabeledContent("Saved posts") {
                            if !saved.posts.isEmpty { Text(saved.posts.count, format: .number) }
                        }
                    }
                }

                Section {
                    NavigationLink("Perch on your watch face", value: Page.face)
                    NavigationLink("Where your login is kept", value: Page.privacy)
                    NavigationLink("Something not working?", value: Page.help)
                }
            }
            .scrollContentBackground(.hidden)
            .overlay {
                GeometryReader { here in
                    // Both in screen coordinates: the list reaches under the status bar,
                    // this overlay does not.
                    if let card {
                        let origin = here.frame(in: .global).origin
                        PerchedBird(mood: status.mood, size: birdSize)
                            .offset(x: card.maxX - origin.x - birdSize - 14,
                                    y: card.minY - origin.y - birdSize * PerchedBird.heightRatio + 1)
                    }
                }
                .allowsHitTesting(false)
            }
            .background(Theme.sky.ignoresSafeArea())
            // Nothing in it on this screen; it only pushed everything down.
            .toolbarVisibility(.hidden, for: .navigationBar)
            .navigationDestination(for: Page.self) { page in
                switch page {
                case .saved: SavedPage()
                case .face: WatchFacePage()
                case .privacy: PrivacyPage()
                case .help: HelpPage()
                case .debug: DiagnosticsScreen()
                }
            }
        }
        .onAppear {
            sync.refreshLinkState()
            #if DEBUG
            if path.isEmpty, let page = PhoneDebug.startPage { path = page }
            #endif
        }
        .confirmationDialog("Remove this account?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { account in
            Button("Remove", role: .destructive) { Task { await app.removeAccount(account.id) } }
        } message: { account in
            Text("\(account.user.map { "@" + $0.screenName } ?? "It") is removed from this iPhone and your Watch. On x.com nothing changes.")
        }
    }

    // MARK: The sentence at the top

    private var header: some View {
        let status = self.status
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(status.title)
                    .font(.largeTitle.weight(.bold))
                    .accessibilityAddTraits(.isHeader)
                Text(status.detail)
                    .font(.body)
                    .foregroundStyle(Color.primary.opacity(0.75))
                if let action = status.action {
                    Button(working ? "One moment…" : action) { run(status.kind) }
                        .quietAction()
                        .disabled(working)
                        .padding(.top, 6)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            // Room for the bird, drawn over the list in `body`.
            Color.clear.frame(height: birdSize * PerchedBird.heightRatio)
        }
        .padding(.top, 4)
        .padding(.horizontal, FullWidthSection.isAvailable ? cardInset : 0)
    }

    private struct Status {
        enum Kind { case relogin, problem(XError), resend, none }
        var kind: Kind = .none
        var title: String
        var detail: String
        var action: String?
        var mood: BirdView.Mood = .happy
    }

    private var status: Status {
        if app.sessionExpired {
            return Status(kind: .relogin, title: "X signed you out", detail: "Log in again and your Watch follows.",
                          action: "Log in again", mood: .puzzled)
        }
        if app.viewer == nil, let error = app.viewerError {
            let words = FriendlyError(error)
            return Status(kind: .problem(error), title: words.title, detail: words.message, action: words.action, mood: .puzzled)
        }
        switch sync.linkState {
        case .upToDate:
            return Status(title: "Your Watch is ready", detail: "It has your account. You can close this app.")
        case .connecting:
            return Status(title: "Checking your Watch", detail: "One moment.")
        case .waiting:
            return Status(kind: .resend, title: "Now open Perch on your Watch", detail: "It picks up your account by itself.",
                          action: "Send it again")
        case .appNotInstalled:
            return Status(title: "Perch isn't on your Watch yet",
                          detail: "Open the Watch app on this iPhone, scroll down to Perch and tap Install.", mood: .puzzled)
        case .noWatch:
            return Status(title: "No Apple Watch here", detail: "Pair one in the Watch app and Perch finds it.", mood: .asleep)
        case .unsupported:
            return Status(title: "No Apple Watch here", detail: "Perch needs an iPhone that is paired with one.", mood: .asleep)
        }
    }

    private func run(_ kind: Status.Kind) {
        switch kind {
        case .relogin: sheet = .login
        case .resend: sync.syncNow()
        case .none: break
        case .problem(let error):
            if case .relogin = error.recovery { sheet = .login; return }
            working = true
            Task {
                defer { working = false }
                switch error.recovery {
                case .refreshEndpoints: try? await app.repairEndpoints()
                case .refreshMaterial: try? await app.refreshMaterial()
                default: break
                }
                await app.reloadState()
            }
        }
    }

    // MARK: Accounts

    private func row(_ account: XAccount) -> some View {
        let active = account.id == app.activeAccountId
        let user = account.user ?? (active ? app.viewer : nil)
        return Button {
            guard !active else { return }
            Task { await app.switchAccount(to: account.id) }
        } label: {
            HStack(spacing: 12) {
                if let user {
                    Avatar(user: user, size: 44)
                } else {
                    Circle().fill(Color(.tertiarySystemFill)).frame(width: 44, height: 44)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(user?.name ?? "X account").font(.headline)
                    if let user {
                        Text("@" + user.screenName).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(typeSize.isAccessibilitySize ? nil : 1)
                Spacer(minLength: 8)
                // With one account there is nothing to tell apart.
                if active, app.accounts.count > 1 {
                    Image(systemName: "checkmark")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(Theme.accent)
                        .accessibilityLabel("In use")
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            Button("Remove", role: .destructive) { removing = account }
        }
        .contextMenu {
            Button("Remove", systemImage: "trash", role: .destructive) { removing = account }
        }
    }
}

// MARK: The rare questions

private struct WatchFacePage: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Hold your watch face, tap Edit, then swipe left until you reach the complications.")
                Text("Tap the spot you want, find Perch in the list and choose one. Press the crown to save.")
                Text("You can pick from:").font(.headline).padding(.top, 8)
                choice("For You", "the newest posts X picked for you")
                choice("Following", "the newest posts from people you follow")
                choice("Notifications", "how many are new, and the latest ones")
                choice("Perch", "the bird, with your unread count")
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(Theme.margin)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .navigationTitle("Watch face")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func choice(_ name: String, _ what: String) -> some View {
        Text("\(Text(name).fontWeight(.semibold)), \(what)")
    }
}

private struct HelpPage: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var sync: PhoneSync
    @EnvironmentObject private var toasts: ToastCenter
    @State private var confirmReset = false
    @State private var confirmLogout = false

    var body: some View {
        List {
            Section {
                Button("Send everything to the Watch again") { confirmReset = true }
                    .confirmationDialog("Send everything again?", isPresented: $confirmReset, titleVisibility: .visible) {
                        Button("Send again") {
                            sync.resetSync()
                            toasts.show("Sent. Open Perch on your Watch")
                        }
                    } message: {
                        Text("Your Watch replaces its accounts with the ones on this iPhone.")
                    }
            } footer: {
                Text("Helps when the Watch shows an old account or asks you to log in.")
            }
            Section {
                Button("Log out everywhere", role: .destructive) { confirmLogout = true }
                    .confirmationDialog("Log out everywhere?", isPresented: $confirmLogout, titleVisibility: .visible) {
                        Button("Log out", role: .destructive) { Task { await app.logout() } }
                    } message: {
                        Text("Removes every account from this iPhone and your Watch. On x.com nothing changes.")
                    }
            }
            Section {
                NavigationLink("Debug", value: AccountsScreen.Page.debug)
                LabeledContent("Version", value: InstallInfo.version)
                if let notice = InstallInfo.expiryNotice { Text(notice).foregroundStyle(.orange) }
            }
        }
        .navigationTitle("Something not working?")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// A list row cuts off what is drawn outside it, such as the shadow of a glass button.
/// The header's row reaches the screen's edges and keeps the distance itself. Older
/// systems have neither glass nor this setting.
private struct FullWidthSection: ViewModifier {
    static var isAvailable: Bool {
        if #available(iOS 26.0, *) { return true }
        return false
    }

    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.listSectionMargins(.horizontal, 0)
        } else {
            content
        }
    }
}
