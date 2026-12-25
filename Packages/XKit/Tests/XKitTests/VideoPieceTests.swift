import XCTest
@testable import XKit

final class VideoPieceTests: XCTestCase {
    private let video = "video-123-1.mp4"
    private func piece(_ offset: Int64, _ length: Int64, total: Int64 = 100) -> VideoPiece {
        VideoPiece(video: video, offset: offset, length: length, total: total)
    }

    func testTheNameSaysEverything() {
        let large = piece(4_000_000_000, 16_777_216, total: 5_000_000_000)
        XCTAssertEqual(VideoPiece(fileName: large.fileName), large)
        for bad in ["", "piece", "piece-0-10-100-", "piece-0-0-100-a.mp4", "piece-90-20-100-a.mp4", "piece--1-10-100-a.mp4",
                    "partial-0-10-100-a.mp4", "piece-0-10-x-a.mp4", "partial-video-1.mp4"] {
            XCTAssertNil(VideoPiece(fileName: bad), bad)
        }
    }

    func testOnlyWhatIsMissing() {
        XCTAssertEqual(VideoPiece.missing(of: video, from: 10, total: 100, have: [], size: 40), [piece(10, 40), piece(50, 40), piece(90, 10)])
        // One is there in the middle, one belongs to another size of the video.
        XCTAssertEqual(VideoPiece.missing(of: video, from: 0, total: 100, have: [piece(30, 40), piece(0, 90, total: 90)], size: 50),
                       [piece(0, 30), piece(70, 30)])
        XCTAssertEqual(VideoPiece.missing(of: video, from: 20, total: 100, have: [piece(10, 90)], size: 50), [])
        XCTAssertEqual(VideoPiece.missing(of: video, from: 100, total: 100, have: [], size: 50), [])
    }

    func testHowFarItGoes() {
        XCTAssertEqual(VideoPiece.reach(of: video, from: 12, total: 100, have: [piece(50, 50), piece(10, 40)]), 100)
        XCTAssertEqual(VideoPiece.reach(of: video, from: 5, total: 100, have: [piece(10, 90)]), 5)
        XCTAssertEqual(VideoPiece.reach(of: video, from: 0, total: 100, have: [piece(0, 40), piece(60, 40)]), 40)
        XCTAssertEqual(VideoPiece.reach(of: "other.mp4", from: 0, total: 100, have: [piece(0, 100)]), 0)
    }
}
