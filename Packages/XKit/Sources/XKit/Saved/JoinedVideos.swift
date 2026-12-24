#if canImport(AVFoundation)
import AVFoundation

/// Several video files behind each other on one timeline. Nothing is written or encoded: the
/// composition points into the files, so it takes no storage and is ready at once.
///
/// One track gives all its files the shape of the first: a tall video in a wide one's track is
/// drawn stretched (simulator, 2026-12-24), and watchOS has no `AVVideoComposition` to correct
/// it. So every shape has its own track, and the player shows the one that is on.
public struct JoinedVideos {
    public let asset: AVComposition
    /// Where a file begins, in seconds, which one it is, and the track with its picture.
    public struct Start: Sendable {
        public let second: Double
        public let index: Int
        public let track: CMPersistentTrackID
    }
    /// A file that could not be read is left out.
    public let starts: [Start]

    /// The files that can share a track: the same proportions (2 % is not visible) and rotation.
    private struct Shape {
        let ratio: Double
        let turned: CGAffineTransform
        let track: AVMutableCompositionTrack

        func fits(_ ratio: Double, _ turned: CGAffineTransform) -> Bool {
            abs(self.ratio / ratio - 1) < 0.02 && self.turned.a == turned.a && self.turned.b == turned.b
                && self.turned.c == turned.c && self.turned.d == turned.d
        }
    }

    /// nil: none of the files could be read.
    public static func make(_ files: [URL]) async -> JoinedVideos? {
        let movie = AVMutableComposition()
        guard let sound = movie.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { return nil }
        var end = CMTime.zero
        var starts: [Start] = []
        var shapes: [Shape] = []
        for (index, url) in files.enumerated() {
            guard !Task.isCancelled else { return nil }
            let file = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let from = try? await file.loadTracks(withMediaType: .video).first,
                  let shown = try? await from.load(.timeRange), shown.duration > .zero,
                  let size = try? await from.load(.naturalSize), size.width > 0, size.height > 0,
                  let turned = try? await from.load(.preferredTransform) else { continue }
            let ratio = Double(size.width / size.height)
            let shape: Shape
            if let same = shapes.first(where: { $0.fits(ratio, turned) }) {
                shape = same
            } else {
                guard let track = movie.addMutableTrack(withMediaType: .video,
                                                        preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
                track.preferredTransform = turned
                shape = Shape(ratio: ratio, turned: turned, track: track)
            }
            guard (try? shape.track.insertTimeRange(shown, of: from, at: end)) != nil else {
                if shape.track.segments.isEmpty { movie.removeTrack(shape.track) }
                continue
            }
            if !shapes.contains(where: { $0.track === shape.track }) { shapes.append(shape) }
            // The sound is often a little shorter or longer than the picture, or missing: each
            // file's starts with its own picture, so nothing drifts over a long playlist.
            if let voice = try? await file.loadTracks(withMediaType: .audio).first,
               let heard = try? await voice.load(.timeRange) {
                let both = CMTimeRangeGetIntersection(heard, otherRange: shown)
                if both.duration > .zero {
                    try? sound.insertTimeRange(both, of: voice, at: end + (both.start - shown.start))
                }
            }
            starts.append(Start(second: end.seconds, index: index, track: shape.track.trackID))
            end = end + shown.duration
        }
        guard !starts.isEmpty else { return nil }
        if sound.segments.isEmpty { movie.removeTrack(sound) }
        return JoinedVideos(asset: movie, starts: starts)
    }
}
#endif
