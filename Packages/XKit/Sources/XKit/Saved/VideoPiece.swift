import Foundation

/// A part of a video that the system loads while Perch is suspended. Its file name says all there is
/// to know about it, so nothing else has to be remembered over a relaunch.
public struct VideoPiece: Hashable, Sendable {
    /// The name the finished video will have.
    public let video: String
    public let offset: Int64
    public let length: Int64
    /// The whole video.
    public let total: Int64

    public var end: Int64 { offset + length }
    public var fileName: String { "piece-\(offset)-\(length)-\(total)-\(video)" }
    public func covers(_ place: Int64) -> Bool { offset <= place && place < end }

    public init(video: String, offset: Int64, length: Int64, total: Int64) {
        self.video = video; self.offset = offset; self.length = length; self.total = total
    }

    public init?(fileName: String) {
        let parts = fileName.split(separator: "-", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 5, parts[0] == "piece", !parts[4].isEmpty,
              let offset = Int64(parts[1]), let length = Int64(parts[2]), let total = Int64(parts[3]),
              offset >= 0, length > 0, total > 0, offset < total, length <= total - offset else { return nil }
        self.init(video: parts[4], offset: offset, length: length, total: total)
    }

    /// What nobody has or is loading yet, from `start` to the end, in pieces of at most `size`.
    public static func missing(of video: String, from start: Int64, total: Int64, have: [VideoPiece],
                               size: Int64) -> [VideoPiece] {
        guard size > 0 else { return [] }
        let have = have.filter { $0.video == video && $0.total == total }
        var result: [VideoPiece] = []
        var at = start
        while at < total {
            if let there = have.filter({ $0.covers(at) }).max(by: { $0.end < $1.end }) {
                at = there.end
                continue
            }
            let next = have.map(\.offset).filter { $0 > at }.min() ?? total
            let end = min(next, total, at + size)
            result.append(VideoPiece(video: video, offset: at, length: end - at, total: total))
            at = end
        }
        return result
    }

    /// How far the video goes without a gap, `start` bytes of it being there already.
    public static func reach(of video: String, from start: Int64, total: Int64, have: [VideoPiece]) -> Int64 {
        let have = have.filter { $0.video == video && $0.total == total }
        var at = start
        while let there = have.filter({ $0.covers(at) }).max(by: { $0.end < $1.end }) { at = there.end }
        return at
    }
}
