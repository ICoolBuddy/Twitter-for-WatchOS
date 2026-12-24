#if canImport(AVFoundation)
import AVFoundation
import XCTest
@testable import XKit

/// The playlist: the Watch app's own test clips (4 s each; `clip-2` has no sound).
final class JoinedVideosTests: XCTestCase {
    private func clip(_ n: Int) -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("PerchWatch/Debug/Fixtures/clip-\(n).mp4")
    }

    /// The parts of a track that hold something: from, to, in seconds.
    private func filled(_ track: AVCompositionTrack) -> [(Double, Double)] {
        track.segments.filter { !$0.isEmpty }.map {
            ($0.timeMapping.target.start.seconds, $0.timeMapping.target.end.seconds)
        }
    }

    func testEachSoundStartsWithItsPicture() async throws {
        let made = await JoinedVideos.make([clip(1), clip(2), clip(3)])
        let joined = try XCTUnwrap(made)
        XCTAssertEqual(joined.starts.map(\.index), [0, 1, 2])
        for (start, expected) in zip(joined.starts, [0.0, 4, 8]) { XCTAssertEqual(start.second, expected, accuracy: 0.1) }
        // Three shapes, three tracks, each with only its own clip.
        let pictures = joined.asset.tracks(withMediaType: .video)
        XCTAssertEqual(pictures.map(\.trackID), joined.starts.map(\.track))
        for (picture, start) in zip(pictures, joined.starts) {
            let parts = filled(picture)
            XCTAssertEqual(parts.count, 1)
            XCTAssertEqual(try XCTUnwrap(parts.first).0, start.second, accuracy: 0.05)
        }
        XCTAssertEqual(pictures.map(\.naturalSize), [CGSize(width: 640, height: 360), CGSize(width: 360, height: 640),
                                                    CGSize(width: 480, height: 480)])
        XCTAssertEqual(joined.asset.duration.seconds, 12, accuracy: 0.2)
        let sound = filled(try XCTUnwrap(joined.asset.tracks(withMediaType: .audio).first))
        XCTAssertEqual(sound.count, 2, "\(sound)")
        XCTAssertEqual(try XCTUnwrap(sound.last).0, joined.starts[2].second, accuracy: 0.05)
    }

    func testTheSameShapeSharesATrack() async throws {
        let made = await JoinedVideos.make([clip(1), clip(3), clip(1)])
        let joined = try XCTUnwrap(made)
        XCTAssertEqual(joined.asset.tracks(withMediaType: .video).count, 2)
        XCTAssertEqual(joined.starts[0].track, joined.starts[2].track)
        XCTAssertNotEqual(joined.starts[0].track, joined.starts[1].track)
    }

    func testStartsWithASilentOne() async throws {
        let made = await JoinedVideos.make([clip(2), clip(1)])
        let joined = try XCTUnwrap(made)
        let sound = filled(try XCTUnwrap(joined.asset.tracks(withMediaType: .audio).first))
        XCTAssertEqual(sound.count, 1)
        XCTAssertEqual(try XCTUnwrap(sound.first).0, joined.starts[1].second, accuracy: 0.05)
    }

    func testUnreadableFiles() async {
        let gone = URL(fileURLWithPath: "/nowhere/none.mp4")
        let some = await JoinedVideos.make([gone, clip(1)])
        XCTAssertEqual(some?.starts.map(\.index), [1])
        let none = await JoinedVideos.make([gone])
        XCTAssertNil(none)
    }
}
#endif
