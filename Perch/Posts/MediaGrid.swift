import SwiftUI
import XKit

/// One to four attachments, laid out like X: one keeps its own shape, more share a tile.
struct MediaGrid: View {
    let media: [XMedia]
    var height: CGFloat = 220
    var onOpen: ((Int) -> Void)?

    private let gap: CGFloat = 3

    var body: some View {
        let shown = Array(media.prefix(4))
        Group {
            if shown.count == 1 {
                tile(0, shown[0])
                    .aspectRatio(max(0.75, min(shown[0].aspectRatio, 2.2)), contentMode: .fit)
                    .frame(maxHeight: 460, alignment: .leading)
            } else {
                HStack(spacing: gap) {
                    column(shown, shown.count == 4 ? [0, 2] : [0])
                    column(shown, shown.count == 2 ? [1] : (shown.count == 3 ? [1, 2] : [1, 3]))
                }
                .frame(height: height)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Theme.mediaCorner, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: Theme.mediaCorner, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
    }

    private func column(_ shown: [XMedia], _ indices: [Int]) -> some View {
        VStack(spacing: gap) {
            ForEach(indices, id: \.self) { i in tile(i, shown[i]) }
        }
    }

    private func tile(_ index: Int, _ m: XMedia) -> some View {
        Button { onOpen?(index) } label: {
            Color.clear
                .overlay {
                    RemoteImage(url: media.count == 1 ? m.fullURL : m.feedURL, placeholderURL: m.previewURL,
                                maxPixel: media.count == 1 ? 1200 : 700)
                }
                .clipped()
                .overlay {
                    if m.type != .photo {
                        Image(systemName: "play.fill")
                            .font(.title3)
                            .foregroundStyle(.white)
                            .frame(width: 54, height: 54)
                            .background(.black.opacity(0.55), in: Circle())
                    }
                }
                .overlay(alignment: .bottomLeading) {
                    if let alt = m.altText, !alt.isEmpty {
                        Text("ALT")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 5))
                            .padding(8)
                            .accessibilityHidden(true)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(onOpen == nil)
        .accessibilityLabel(label(m, index))
        .accessibilityAddTraits(.isImage)
    }

    private func label(_ m: XMedia, _ index: Int) -> String {
        let kind = m.type == .photo ? "Photo" : "Video"
        let position = media.count > 1 ? " \(index + 1) of \(media.count)" : ""
        if let alt = m.altText, !alt.isEmpty { return "\(kind)\(position): \(alt)" }
        return kind + position
    }
}
