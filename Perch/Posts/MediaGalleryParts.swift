import SwiftUI
import AVKit
import AVFoundation
import Combine
import XKit

/// One page of the gallery: the photo or video plus its ALT text control.
struct MediaGalleryPage: View {
    let media: XMedia
    let isActive: Bool
    @Binding var zoomed: Bool
    @State private var showsAlt = false

    var body: some View {
        ZStack {
            if media.type == .photo {
                GalleryPhotoPage(media: media, isActive: isActive, zoomed: $zoomed)
            } else {
                GalleryVideoPage(media: media, isActive: isActive)
            }
            if let alt = media.altText, !alt.isEmpty {
                altControls(alt)
            }
        }
    }

    private func altControls(_ alt: String) -> some View {
        VStack {
            Spacer()
            HStack {
                VStack(alignment: .leading, spacing: 8) {
                    if showsAlt {
                        Text(alt)
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .padding(12)
                            .background(.black.opacity(0.7),
                                        in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button { showsAlt.toggle() } label: {
                        Text("ALT")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 44)
                            .background(.black.opacity(0.55), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(showsAlt ? "Hide image description" : "Show image description")
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
        }
    }
}

/// A photo page: pinch or double-tap to zoom, drag to pan while zoomed. A drag
/// down at normal zoom is handled by the gallery's close gesture.
private struct GalleryPhotoPage: View {
    let media: XMedia
    let isActive: Bool
    @Binding var zoomed: Bool

    @State private var baseZoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var dragStart: CGSize = .zero
    @State private var bounds: CGSize = .zero

    private var scale: CGFloat { min(max(baseZoom * pinch, 1), 4) }

    private var feed: (url: URL, maxPixel: Int) { ImageLoader.feedImage(for: media) }

    var body: some View {
        GeometryReader { geo in
            RemoteImage(url: media.fullURL, placeholderURL: media.previewURL, maxPixel: 1200,
                        contentMode: .fit, fallbackURL: feed.url, fallbackMaxPixel: feed.maxPixel)
                .frame(width: geo.size.width, height: geo.size.height)
                .scaleEffect(scale)
                .offset(clamped(offset, in: geo.size, zoom: baseZoom))
                .contentShape(Rectangle())
                .gesture(panGesture, including: baseZoom > 1.05 ? GestureMask.all : GestureMask())
                .simultaneousGesture(magnification)
                .onTapGesture(count: 2) { toggleZoom() }
                .onAppear { bounds = geo.size }
                .onChange(of: geo.size) { _, size in bounds = size }
        }
        .onChange(of: isActive) { _, active in
            if active {
                zoomed = baseZoom > 1.05
            } else {
                baseZoom = 1
                offset = .zero
                dragStart = .zero
                zoomed = false
            }
        }
        .onDisappear { zoomed = false }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(media.altText ?? "Photo")
        .accessibilityAddTraits(.isImage)
    }

    private var magnification: some Gesture {
        MagnificationGesture()
            .updating($pinch) { value, state, _ in state = value }
            .onEnded { value in
                let next = min(max(baseZoom * value, 1), 4)
                withAnimation(.easeOut(duration: 0.2)) {
                    if next <= 1.05 {
                        baseZoom = 1
                        offset = .zero
                    } else {
                        baseZoom = next
                        offset = clamped(offset, in: bounds, zoom: next)
                    }
                }
                dragStart = next <= 1.05 ? .zero : offset
                zoomed = next > 1.05
            }
    }

    private var panGesture: some Gesture {
        DragGesture()
            .onChanged { value in
                guard baseZoom > 1.05 else { return }
                let next = CGSize(width: dragStart.width + value.translation.width,
                                  height: dragStart.height + value.translation.height)
                offset = clamped(next, in: bounds, zoom: baseZoom)
            }
            .onEnded { _ in dragStart = offset }
    }

    private func toggleZoom() {
        let next: CGFloat = baseZoom > 1.05 ? 1 : 2.5
        withAnimation(.easeOut(duration: 0.2)) {
            baseZoom = next
            offset = .zero
        }
        dragStart = .zero
        zoomed = next > 1.05
    }

    private func clamped(_ o: CGSize, in size: CGSize, zoom: CGFloat) -> CGSize {
        guard size.width > 0, size.height > 0, zoom > 1.05 else { return .zero }
        let ratio = CGFloat(media.aspectRatio > 0 ? media.aspectRatio : 1)
        let fittedWidth = min(size.width, size.height * ratio)
        let fittedHeight = fittedWidth / ratio
        let maxX = max(0, (fittedWidth * zoom - size.width) / 2)
        let maxY = max(0, (fittedHeight * zoom - size.height) / 2)
        return CGSize(width: min(maxX, max(-maxX, o.width)),
                      height: min(maxY, max(-maxY, o.height)))
    }
}

/// A video or GIF page with the system player's controls.
private struct GalleryVideoPage: View {
    let media: XMedia
    let isActive: Bool
    @State private var player: AVPlayer?
    @State private var failed = false

    var body: some View {
        ZStack {
            Color.black
            if let player {
                VideoPlayer(player: player)
            } else if failed {
                Label("This video can't play.", systemImage: "exclamationmark.triangle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                ProgressView().tint(.white)
            }
        }
        .onAppear { if isActive { start() } }
        .onChange(of: isActive) { _, active in
            if active { start() } else { stop() }
        }
        .onDisappear { stop() }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.didPlayToEndTimeNotification)) { note in
            guard media.type == .gif,
                  let item = note.object as? AVPlayerItem,
                  item === player?.currentItem else { return }
            player?.seek(to: .zero)
            player?.play()
        }
    }

    private func start() {
        // Opened full screen on purpose: play with sound, also with the silent switch on.
        if media.type != .gif { try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback) }
        if let player {
            player.play()
            return
        }
        guard let url = media.playbackURL() ?? media.lowestBitrateMP4 else {
            failed = true
            return
        }
        let p = AVPlayer(url: url)
        p.actionAtItemEnd = media.type == .gif ? .none : .pause
        player = p
        p.play()
    }

    private func stop() {
        player?.pause()
        guard media.type != .gif else { return }
        // Give music that was playing before back its turn.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}
