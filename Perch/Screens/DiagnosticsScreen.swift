import Foundation
import SwiftUI
import XKit

/// Everything technical in one place: where the query IDs and signing key come from,
/// the optional update link, the Watch link, the request log and the app signature.
struct DiagnosticsScreen: View {
    @EnvironmentObject private var app: AppModel
    @EnvironmentObject private var sync: PhoneSync

    @State private var overrideURL = ""
    @State private var overrideMessage: String?
    @State private var overrideFailed = false
    @State private var endpointsMessage: String?
    @State private var materialMessage: String?
    @State private var busy: Busy?

    private enum Busy: Equatable { case endpoints, material, override }

    var body: some View {
        List {
            endpointsSection
            signingSection
            overrideSection
            watchSection
            logSection
            appSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Debug")
        .task { overrideURL = app.remoteOverrideURL?.absoluteString ?? "" }
    }

    // MARK: Query IDs

    private var endpointsSection: some View {
        Section {
            LabeledContent("Query IDs updated", value: InstallInfo.configDate(app.endpointsUpdatedAt))
            LabeledContent("Session", value: app.sessionExpired ? "Expired (401)" : "Active")
            if let error = app.viewerError {
                LabeledContent("Profile check") {
                    Text(error.localizedDescription)
                        .font(.footnote)
                        .multilineTextAlignment(.trailing)
                }
            }
            Button {
                refreshEndpoints()
            } label: {
                HStack {
                    Text("Refresh endpoints")
                    if busy == .endpoints { Spacer(); ProgressView() }
                }
            }
            .disabled(busy != nil)
            if let endpointsMessage {
                Text(endpointsMessage).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("X endpoints")
        } footer: {
            Text("Perch reads X's current GraphQL query IDs from x.com's web app. A remote update link is checked first.")
        }
    }

    private func refreshEndpoints() {
        guard busy == nil else { return }
        busy = .endpoints
        endpointsMessage = nil
        Task {
            do {
                try await app.refreshEndpoints()
                endpointsMessage = "Endpoints updated (\(InstallInfo.configDate(app.endpointsUpdatedAt)))."
            } catch {
                endpointsMessage = "Failed: " + XError.from(error).localizedDescription
            }
            busy = nil
        }
    }

    // MARK: Signing key

    private var signingSection: some View {
        Section {
            LabeledContent("Signing key", value: app.materialSummary)
            Button {
                refreshMaterial()
            } label: {
                HStack {
                    Text("Refresh signing key")
                    if busy == .material { Spacer(); ProgressView() }
                }
            }
            .disabled(busy != nil || !app.isLoggedIn)
            if let materialMessage {
                Text(materialMessage).font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("Signing key")
        } footer: {
            Text("X rejects requests without current signing material. Perch fetches new material automatically when X rejects the old one, and sends it to the Watch.")
        }
    }

    private func refreshMaterial() {
        guard busy == nil else { return }
        busy = .material
        materialMessage = nil
        Task {
            do {
                try await app.refreshMaterial()
                materialMessage = "Signing key updated (\(app.materialSummary))."
            } catch {
                materialMessage = "Couldn't refresh: " + XError.from(error).localizedDescription
            }
            busy = nil
        }
    }

    // MARK: Update link

    private var overrideSection: some View {
        Section {
            TextField("Web address", text: $overrideURL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .onSubmit { saveOverride() }
            Button {
                saveOverride()
            } label: {
                HStack {
                    Text("Save link")
                    if busy == .override { Spacer(); ProgressView() }
                }
            }
            .disabled(busy != nil)
            if let overrideMessage {
                Text(overrideMessage)
                    .font(.footnote)
                    .foregroundStyle(overrideFailed ? Color.orange : Color.secondary)
            }
        } header: {
            Text("Update link")
        } footer: {
            Text("Optional. An https address of an endpoints.json file, for example the raw file in a GitHub repo. Perch checks it first when refreshing endpoints. Leave it empty and save to remove it.")
        }
    }

    private func saveOverride() {
        guard busy == nil else { return }
        let trimmed = overrideURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            busy = .override
            overrideMessage = nil
            Task {
                await app.setRemoteOverride("")
                overrideURL = app.remoteOverrideURL?.absoluteString ?? ""
                overrideFailed = false
                overrideMessage = "Update link removed."
                busy = nil
            }
            return
        }
        guard let url = URL(string: trimmed), url.scheme?.lowercased() == "https",
              let host = url.host, !host.isEmpty else {
            overrideFailed = true
            overrideMessage = "Enter a full https:// address, for example https://example.com/endpoints.json."
            return
        }
        busy = .override
        overrideMessage = nil
        Task {
            await app.setRemoteOverride(trimmed)
            overrideURL = app.remoteOverrideURL?.absoluteString ?? trimmed
            overrideFailed = false
            overrideMessage = "Saved (\(host)). It is checked first when you refresh endpoints."
            busy = nil
        }
    }

    // MARK: Watch link

    private var watchSection: some View {
        Section {
            LabeledContent("Link", value: watchLinkText)
            LabeledContent("Paired", value: sync.isPaired ? "Yes" : "No")
            LabeledContent("App installed", value: sync.isWatchAppInstalled ? "Yes" : "No")
            LabeledContent("Sent", value: sync.lastSent.map(Self.timeText) ?? "Never")
            LabeledContent("Confirmed", value: sync.isConfirmed ? (sync.lastAckAt.map(Self.timeText) ?? "Yes") : "No")
            LabeledContent("Confirmed sequence", value: sync.lastAckSeq > 0 ? String(sync.lastAckSeq) : "None")
            LabeledContent("Status", value: sync.statusText)
            if let error = sync.messageErrorText {
                LabeledContent("Live delivery") {
                    Text(error).font(.footnote).multilineTextAlignment(.trailing)
                }
            }
        } header: {
            Text("Watch link")
        }
    }

    private var watchLinkText: String {
        switch sync.linkState {
        case .unsupported: return "WatchConnectivity unavailable"
        case .connecting: return "Connecting"
        case .noWatch: return "No paired Watch"
        case .appNotInstalled: return "App not installed"
        case .waiting: return "Waiting for confirmation"
        case .upToDate: return "Up to date"
        }
    }

    private static func timeText(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    // MARK: Request log

    private var logSection: some View {
        Section {
            NavigationLink("Request log") { DebugLogView() }
        } header: {
            Text("Requests")
        } footer: {
            Text("Recent requests, redacted on insert: cookie and token values never reach the log.")
        }
    }

    // MARK: App

    private var appSection: some View {
        Section {
            LabeledContent("Version", value: InstallInfo.version)
            LabeledContent("Bundle", value: Bundle.main.bundleIdentifier ?? "Unknown")
            LabeledContent("App signature") {
                Text(ProvisioningInfo.reminder() ?? (ProvisioningInfo.current.daysLeft == nil ? "None" : "Valid"))
                    .foregroundStyle(InstallInfo.expiryIsUrgent ? Color.orange : Color.secondary)
            }
            if let expires = InstallInfo.expiresAtText {
                LabeledContent("Signature expires", value: expires)
            }
        } header: {
            Text("App")
        }
    }
}
