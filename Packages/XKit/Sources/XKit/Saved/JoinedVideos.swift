#if canImport(AVFoundation)
import AVFoundation

/// Several video files behind each other on one timeline. Nothing is written or encoded: the
/// composition points into the files, so it takes no storage and is ready at once.
///
/// watchOS has no `AVVideoComposition`, so a file cannot be given its own size or rotation here.
public struct JoinedVideos {
    public let asset: AVComposition
    /// Where each file begins, in seconds, and which one it is. A file that could not be read is
    /// left out.
    public let starts: [(second: Double, index: Int)]

    /// nil: none of the files could be read.
    public static func make(_ files: [URL]) async -> JoinedVideos? {
        let movie = AVMutableComposition()
        guard let picture = movie.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let sound = movie.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid)
        else { return nil }
        var end = CMTime.zero
        var starts: [(second: Double, index: Int)] = []
        for (index, url) in files.enumerated() {
            guard !Task.isCancelled else { return nil }
            let file = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            guard let from = try? await file.loadTracks(withMediaType: .video).first,
                  let shown = try? await from.load(.timeRange), shown.duration > .zero,
                  (try? picture.insertTimeRange(shown, of: from, at: end)) != nil else { continue }
            if starts.isEmpty, let turned = try? await from.load(.preferredTransform) {
                picture.preferredTransform = turned
            }
            // The sound is often a little shorter or longer than the picture, or missing: each
            // file's starts with its own picture, so nothing drifts over a long playlist.
            if let voice = try? await file.loadTracks(withMediaType: .audio).first,
               let heard = try? await voice.load(.timeRange) {
                let both = CMTimeRangeGetIntersection(heard, otherRange: shown)
                if both.duration > .zero {
                    try? sound.insertTimeRange(both, of: voice, at: end + (both.start - shown.start))
                }
            }
            starts.append((end.seconds, index))
            end = end + shown.duration
        }
        guard !starts.isEmpty else { return nil }
        if sound.segments.isEmpty { movie.removeTrack(sound) }
        return JoinedVideos(asset: movie, starts: starts)
    }
}
#endif
