import SwiftUI
import XKit

struct MediaGallery: View {
    let gallery: AppRouter.Gallery

    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var toasts: ToastCenter
    @State private var index: Int
    @State private var zoomed = false
    @GestureState private var dragLive: CGFloat = 0
    @State private var dragSettle: CGFloat = 0
    @State private var saving = false

    init(gallery: AppRouter.Gallery) {
        self.gallery = gallery
        let start = gallery.media.isEmpty ? 0 : min(max(gallery.index, 0), gallery.media.count - 1)
        _index = State(initialValue: start)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if gallery.media.isEmpty {
                emptyState
            } else {
                pager
                    .offset(y: max(0, dragLive + dragSettle))
                    .ignoresSafeArea()
            }
            topBar
            if gallery.media.count > 1 { counter }
        }
        .environment(\.colorScheme, .dark)
        .simultaneousGesture(dismissDrag)
        .onChange(of: index, initial: true) { _, _ in
            zoomed = false
            dragSettle = 0
        }
        .accessibilityAction(named: "Close") { dismiss() }
    }

    @ViewBuilder private var pager: some View {
        if gallery.media.count == 1 {
            MediaGalleryPage(media: gallery.media[0], isActive: true, zoomed: $zoomed)
        } else {
            TabView(selection: $index) {
                ForEach(gallery.media.indices, id: \.self) { i in
                    MediaGalleryPage(media: gallery.media[i],
                                     isActive: index == i,
                                     zoomed: index == i ? $zoomed : .constant(false))
                        .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
    }

    private var currentMedia: XMedia? {
        gallery.media.indices.contains(index) ? gallery.media[index] : nil
    }

    private var topBar: some View {
        VStack {
            HStack(spacing: 12) {
                Button { dismiss() } label: { circleIcon("xmark") }
                    .accessibilityLabel("Close")
                Spacer()
                if let media = currentMedia {
                    if let url = shareURL(for: media) {
                        ShareLink(item: url) { circleIcon("square.and.arrow.up") }
                            .accessibilityLabel("Share")
                    }
                    Button { Task { @MainActor in await self.save(media) } } label: {
                        if saving {
                            ProgressView()
                                .tint(.white)
                                .frame(width: 44, height: 44)
                                .background(.black.opacity(0.45), in: Circle())
                        } else {
                            circleIcon("square.and.arrow.down")
                        }
                    }
                    .disabled(saving)
                    .accessibilityLabel("Save to Photos")
                }
            }
            .padding(.horizontal, 12)
            .padding(.top, 8)
            Spacer()
        }
    }

    private func circleIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.headline)
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(.black.opacity(0.45), in: Circle())
            .contentShape(Circle())
    }

    private var counter: some View {
        VStack {
            Spacer()
            Text("\(index + 1) of \(gallery.media.count)")
                .font(.footnote)
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.85))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(.black.opacity(0.45), in: Capsule())
                .padding(.bottom, 12)
                .accessibilityHidden(true)
        }
    }

    private var emptyState: some View {
        MessageState(mood: .puzzled, title: "Nothing to show",
                     message: "This attachment isn't available.")
    }

    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 20)
            .updating($dragLive) { value, state, _ in
                guard !zoomed else { return }
                let dy = value.translation.height
                guard dy > 0, abs(dy) > abs(value.translation.width) else { return }
                state = dy
            }
            .onEnded { value in
                guard !zoomed else { return }
                let dy = value.translation.height
                guard dy > 0, dy > abs(value.translation.width) * 1.2 else { return }
                let predicted = value.predictedEndTranslation.height
                if dy > 120 || (dy > 40 && predicted > 240) {
                    dragSettle = max(0, dy)
                    dismiss()
                } else if dy > 0 {
                    dragSettle = dy
                    withAnimation(.easeOut(duration: 0.2)) { dragSettle = 0 }
                }
            }
    }

    private func shareURL(for media: XMedia) -> URL? {
        gallery.tweet?.webURL ?? (media.type == .photo ? media.fullURL : media.playbackURL())
    }

    @MainActor private func save(_ media: XMedia) async {
        guard !saving else { return }
        saving = true
        defer { saving = false }
        do {
            try await MediaSaver.save(media)
            toasts.show("Saved to Photos")
        } catch {
            let text = (error as? MediaSaveError)?.localizedDescription
                ?? "Couldn't save this. Check your connection and try again."
            toasts.show(text, style: .problem)
        }
    }
}
