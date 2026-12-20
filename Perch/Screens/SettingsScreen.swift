import SwiftUI
import XKit

/// Reading, video and storage choices, plus the way into Diagnostics.
struct SettingsScreen: View {
    @EnvironmentObject private var toasts: ToastCenter
    @AppStorage(PerchSettings.autoRefreshOnOpen) private var autoRefreshOnOpen = true
    @AppStorage(PerchSettings.backgroundVideo) private var backgroundVideo = true

    @State private var cacheBytes: Int64?
    @State private var confirmClear = false
    @State private var clearing = false

    var body: some View {
        List {
            readingSection
            videosSection
            storageSection
            aboutSection
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Settings")
        .task { await refreshCacheSize() }
        .confirmationDialog("Clear the image cache?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear", role: .destructive) { clearCache() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(cacheClearMessage)
        }
    }

    private var readingSection: some View {
        Section {
            Toggle("Refresh when opening", isOn: $autoRefreshOnOpen)
        } header: {
            Text("Reading")
        } footer: {
            Text("When off, Home shows saved posts until you pull to refresh.")
        }
    }

    private var videosSection: some View {
        Section {
            Toggle("Keep playing in the background", isOn: $backgroundVideo)
        } header: {
            Text("Videos")
        } footer: {
            Text("Videos keep playing when you leave Perch or lock the screen, with controls on the Lock Screen and in Control Center.")
        }
    }

    private var storageSection: some View {
        Section {
            LabeledContent("Image cache") {
                if let cacheBytes {
                    Text(ImageCacheStore.format(cacheBytes))
                } else {
                    ProgressView()
                        .accessibilityLabel("Checking image cache size")
                }
            }
            Button("Clear image cache", role: .destructive) {
                confirmClear = true
            }
            .disabled(clearing || (cacheBytes ?? 0) == 0)
        } header: {
            Text("Storage")
        } footer: {
            Text("Pictures and avatars you have already seen are kept so they open instantly. Clearing them frees space; they download again when shown.")
        }
    }

    private var aboutSection: some View {
        Section {
            LabeledContent("Version", value: InstallInfo.version)
            if let notice = InstallInfo.expiryNotice {
                LabeledContent("Install") {
                    Text(notice)
                        .foregroundStyle(InstallInfo.expiryIsUrgent ? Color.orange : Color.secondary)
                }
            }
            NavigationLink(value: PhoneRoute.diagnostics) {
                Label("Diagnostics", systemImage: "hammer")
            }
        } header: {
            Text("About")
        } footer: {
            Text("Diagnostics shows the technical details of Perch's requests.")
        }
    }

    private var cacheClearMessage: String {
        guard let cacheBytes, cacheBytes > 0 else {
            return "Cached images are removed. They download again when shown."
        }
        return "\(ImageCacheStore.format(cacheBytes)) of cached images will be removed. They download again the next time they are shown."
    }

    private func refreshCacheSize() async {
        cacheBytes = await ImageCacheStore.sizeBytes()
    }

    private func clearCache() {
        guard !clearing else { return }
        clearing = true
        Task {
            let freed = await ImageCacheStore.clear()
            cacheBytes = await ImageCacheStore.sizeBytes()
            clearing = false
            toasts.show(freed > 0 ? "Cleared \(ImageCacheStore.format(freed))" : "Image cache cleared")
        }
    }
}
