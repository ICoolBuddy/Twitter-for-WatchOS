import SwiftUI
import XKit

/// Settings: a short list of plain topics. Everything technical is behind Debug.
struct WatchSettingsView: View {
    @EnvironmentObject private var app: AppModel

    var body: some View {
        List {
            Section {
                if let u = app.activeAccount?.user ?? app.viewer {
                    NavigationLink(value: Route.profileMe) { UserRow(user: u) }
                        .buttonStyle(.swipeSafeRow)
                }
            }
            Section {
                row(.display, "Display", "textformat.size", .blue)
                row(.feed, "Feed", "house.fill", .indigo)
                row(.notifications, "Notifications", "bell.fill", .red)
                row(.battery, "Battery & data", "bolt.fill", .green)
                row(.sound, "Sound & touch", "speaker.wave.2.fill", .pink)
            }
            Section {
                row(.account, "Account", "person.fill", .gray)
                row(.debug, "Debug", "wrench.and.screwdriver.fill", .orange)
            }
        }
        .screenTitle("Settings")
        // crown-lab measurement hook (DEBUG only): `probe.settings`.
        .crownProbe("settings")
        .swipeBack()
    }

    private func row(_ page: SettingsPage, _ title: String, _ symbol: String, _ color: Color) -> some View {
        NavigationLink(value: Route.settingsPage(page)) {
            HStack(spacing: 10) {
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(color.gradient, in: Circle())
                    .accessibilityHidden(true)
                Text(title)
            }
        }
        .buttonStyle(.swipeSafeRow)
        .accessibilityIdentifier("settings." + page.rawValue)
    }
}

struct SettingsPageView: View {
    let page: SettingsPage

    var body: some View {
        content.modifier(AccentTint()).swipeBack()
    }

    @ViewBuilder private var content: some View {
        switch page {
        case .display: DisplaySettings()
        case .feed: FeedSettings()
        case .notifications: NotificationSettings()
        case .battery: BatterySettings()
        case .sound: SoundSettings()
        case .account: AccountSettings()
        case .debug: DebugSettings()
        }
    }
}

// MARK: Display

private struct DisplaySettings: View {
    @AppStorage(PerchSettings.textScale) private var textScale = 1.0
    @AppStorage(PerchSettings.boldText) private var boldText = false
    @AppStorage(PerchSettings.accent) private var accent = AccentChoice.blue.rawValue
    @AppStorage(PerchSettings.photos) private var photos = PhotoStyle.large.rawValue
    @AppStorage(PerchSettings.showActions) private var showActions = true
    @AppStorage(PerchSettings.showCounts) private var showCounts = true
    @AppStorage(PerchSettings.feedPopup) private var feedPopup = true

    var body: some View {
        List {
            Section {
                preview.listRowBackground(Color.clear)
                Slider(value: $textScale, in: PerchSettings.textScaleRange, step: 0.1) {
                    Text("Text size")
                } minimumValueLabel: {
                    Image(systemName: "textformat.size.smaller")
                } maximumValueLabel: {
                    Image(systemName: "textformat.size.larger")
                }
                .accessibilityValue("\(Int((textScale * 100).rounded())) percent")
                .ownsSidewaysDrags()
                // It draws its own platter.
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets())
                Toggle("Bold text", isOn: $boldText)
            } header: {
                Text("Text size \(Int((textScale * 100).rounded()))%")
            }

            Section {
                VStack(spacing: 8) {
                    ForEach(AccentChoice.rows, id: \.self) { row in
                        HStack(spacing: 6) {
                            ForEach(row) { choice in
                                Button { accent = choice.rawValue } label: {
                                    Circle()
                                        .fill(choice.color)
                                        .frame(width: 34, height: 34)
                                        .overlay {
                                            if accent == choice.rawValue {
                                                Image(systemName: "checkmark")
                                                    .font(.system(size: 14, weight: .bold))
                                                    .foregroundStyle(choice.textColor)
                                            }
                                        }
                                        .frame(maxWidth: row.count == 1 ? 52 : .infinity, minHeight: 40)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.swipeSafe)
                                .accessibilityLabel(choice.label)
                                .accessibilityAddTraits(accent == choice.rawValue ? .isSelected : [])
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text("Colour")
            } footer: {
                Text("For titles, switches, badges and chosen buttons.")
            }

            Section {
                Picker("Photos", selection: $photos) {
                    ForEach(PhotoStyle.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Toggle("Buttons under posts", isOn: $showActions)
                if showActions { Toggle("Numbers on buttons", isOn: $showCounts) }
                Toggle("Feed name popup", isOn: $feedPopup)
            } header: {
                Text("Posts")
            } footer: {
                Text("An opened post always shows its photos and buttons.")
            }
        }
        .screenTitle("Display")
    }

    /// What a post will look like, changing with the slider.
    private var preview: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Perch").font(.system(size: 17 * textScale, weight: .bold))
            Text("This is how posts will look.")
                .font(.system(size: 19 * textScale, weight: boldText ? .semibold : .regular))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: Feed

private struct FeedSettings: View {
    @AppStorage(PerchSettings.startFeed) private var startFeed = StartFeed.forYou.rawValue
    @AppStorage(PerchSettings.autoRefreshOnOpen) private var autoRefreshOnOpen = true

    var body: some View {
        List {
            Section {
                Picker("Start on", selection: $startFeed) {
                    ForEach(StartFeed.allCases) { Text($0.label).tag($0.rawValue) }
                }
            }
            Section {
                Toggle("Refresh when opening", isOn: $autoRefreshOnOpen)
            } footer: {
                Text("When off, you see the last posts until you refresh.")
            }
        }
        .screenTitle("Feed")
    }
}

// MARK: Notifications

private struct NotificationSettings: View {
    @EnvironmentObject private var app: AppModel
    @AppStorage(PerchSettings.checkNotifications) private var checks = true
    @AppStorage(UnreadAlerts.enabledKey) private var alerts = false
    @AppStorage(SavedAlerts.enabledKey) private var savedAlerts = true
    @State private var refused = false

    var body: some View {
        List {
            Section {
                Toggle("Check for new ones", isOn: $checks)
                    .accessibilityIdentifier("settings.checks")
            } footer: {
                Text(checks
                     ? "Perch looks now and then, about as often as you choose in Battery & data."
                     : "Perch never looks for notifications by itself, so this uses no battery. You can still open the list from the menu.")
            }
            if checks {
                Section {
                    Toggle("Alert me", isOn: $alerts)
                    if refused {
                        Text("Allow notifications for Perch in the Watch app on your iPhone first.")
                            .font(.caption2).foregroundStyle(.orange)
                    }
                } footer: {
                    Text("A tap on the wrist when there is something new. It can come late: watchOS decides when Perch may look.")
                }
            }
            Section {
                Toggle("Saved videos", isOn: $savedAlerts)
                    .accessibilityIdentifier("settings.savedAlerts")
            } footer: {
                Text("Tells you when a video has finished downloading while your wrist was down.")
            }
        }
        .screenTitle("Notifications")
        .onChange(of: checks) { _, on in
            if on {
                BackgroundRefresh.scheduleSoon()
                Task {
                    await app.refreshBadge(force: true)
                    // Also when the count is still 0: the face said "Checks are off".
                    await ComplicationPublisher.publish()
                }
            } else {
                app.forgetBadge()
                UnreadAlerts.clear()
                Task { await ComplicationPublisher.publish() }
            }
        }
        .onChange(of: savedAlerts) { _, on in
            guard on else { return }
            Task {
                refused = !(await UnreadAlerts.requestPermission())
                if refused { savedAlerts = false }
            }
        }
        .onChange(of: alerts) { _, on in
            guard on else { return }
            Task {
                refused = !(await UnreadAlerts.requestPermission())
                if refused { alerts = false }
            }
        }
    }
}

// MARK: Battery & data

private struct BatterySettings: View {
    @AppStorage(PerchSettings.backgroundFeed) private var backgroundFeed = true
    @AppStorage(PerchSettings.checkNotifications) private var checks = true
    @AppStorage(PerchSettings.backgroundMinutes) private var minutes = 30
    @AppStorage(PerchSettings.preload) private var preload = true

    var body: some View {
        List {
            Section {
                Toggle("Posts in background", isOn: $backgroundFeed)
                if backgroundFeed || checks {
                    Picker("About every", selection: $minutes) {
                        Text("15 minutes").tag(15)
                        Text("30 minutes").tag(30)
                        Text("1 hour").tag(60)
                        Text("2 hours").tag(120)
                    }
                }
            } footer: {
                Text(backgroundFeed || checks
                     ? "Keeps your watch face and feed fresh. watchOS has the last word on when."
                     : "Perch does nothing while it is closed.")
            }
            Section {
                Toggle("Load photos ahead", isOn: $preload)
            } footer: {
                Text("Photos are ready before you scroll to them. Off uses less data.")
            }
        }
        .screenTitle("Battery & data")
        .onChange(of: backgroundFeed) { _, _ in BackgroundRefresh.scheduleSoon() }
        .onChange(of: minutes) { _, _ in BackgroundRefresh.scheduleSoon() }
    }
}

// MARK: Sound & touch

private struct SoundSettings: View {
    @AppStorage(PerchSettings.haptics) private var haptics = true
    @AppStorage(PerchSettings.backgroundVideo) private var backgroundVideo = true
    @AppStorage(PerchSettings.loopVideos) private var loopVideos = false

    var body: some View {
        List {
            Section {
                Toggle("Vibrations", isOn: $haptics)
            } footer: {
                Text("A small tap when you like, repost or send.")
            }
            Section {
                Toggle("Keep videos playing", isOn: $backgroundVideo)
            } footer: {
                Text("Sound goes on with your wrist down or outside Perch, through Bluetooth headphones.")
            }
            Section {
                Toggle("Loop videos", isOn: $loopVideos)
            } footer: {
                Text("A video starts again when it ends.")
            }
        }
        .screenTitle("Sound & touch")
    }
}

// MARK: iPhone & account

private struct AccountSettings: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var sync: WatchSync
    @State private var confirmLogout = false

    var body: some View {
        List {
            Section {
                Button(action: SwipeGuard.run { sync.syncNow() }) {
                    Label("Sync from iPhone", systemImage: "arrow.triangle.2.circlepath")
                }
                // Only when it is near: past that date the app simply stops launching.
                if let signature = ProvisioningInfo.reminder() {
                    Text(signature)
                        .font(.caption2)
                        .foregroundStyle(ProvisioningInfo.isUrgent() ? Color.orange : Color.secondary)
                }
            } footer: {
                Text(sync.statusText)
            }
            if app.isLoggedIn {
                Section {
                    Button(role: .destructive, action: SwipeGuard.run { confirmLogout = true }) {
                        Label("Log out", systemImage: "rectangle.portrait.and.arrow.right")
                    }
                } footer: {
                    Text("Add or remove accounts in Perch on your iPhone.")
                }
            }
        }
        .screenTitle("Account")
        .confirmationDialog("Log out of Perch on Watch and iPhone?", isPresented: $confirmLogout) {
            Button("Log out", role: .destructive) { Task { await app.logout() } }
        }
    }
}

// MARK: Debug

/// Everything technical, for finding out why something does not work.
private struct DebugSettings: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var sync: WatchSync
    @State private var message: String?
    @State private var working = false

    var body: some View {
        List {
            Section {
                NavigationLink("Request log", value: Route.debugLog)
                    .buttonStyle(.swipeSafeRow)
                NavigationLink("Playback log", value: Route.playbackLog)
                    .buttonStyle(.swipeSafeRow)
            } footer: {
                Text("You never need this page for normal use.")
            }
            Section("Repair") {
                Button(working ? "Working…" : "Update endpoints", action: SwipeGuard.run {
                    run { try await app.refreshEndpoints(scrape: true) }
                })
                .disabled(working)
                Button("Refresh signing key", action: SwipeGuard.run {
                    run { try await app.refreshMaterial() }
                })
                .disabled(working || !app.isLoggedIn)
                if let message { Text(message).font(.caption2).foregroundStyle(.secondary) }
            }
            Section("Details") {
                detail("Version", version)
                detail("Endpoints", app.endpointsUpdatedAt.isEmpty ? "bundled" : String(app.endpointsUpdatedAt.prefix(10)))
                detail("Key", app.materialSummary)
                detail("App group", AppGroup.identifier ?? "none (no complications)")
                if sync.lastPayloadBytes > 0 {
                    detail("Last sync", ByteCountFormatter.string(fromByteCount: Int64(sync.lastPayloadBytes), countStyle: .file))
                }
                detail("Connection", LinkBudget.bytesPerSecond.map(TransferMonitor.formatRate) ?? "not measured yet")
            }
        }
        .screenTitle("Debug")
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "?") (\(info?["CFBundleVersion"] as? String ?? "?"))"
    }

    private func detail(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(name).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.footnote)
        }
        .accessibilityElement(children: .combine)
    }

    private func run(_ op: @escaping () async throws -> Void) {
        Task {
            working = true
            message = nil
            defer { working = false }
            do {
                try await op()
                message = "Done."
                Haptics.success()
            } catch {
                message = XError.from(error).localizedDescription
                Haptics.failure()
            }
        }
    }
}
