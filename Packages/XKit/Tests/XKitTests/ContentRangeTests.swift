import XCTest
@testable import XKit

final class ContentRangeTests: XCTestCase {
    func testReadsWhatXSends() {
        let range = ContentRange("bytes 1048576-2097151/37230206")
        XCTAssertEqual(range?.start, 1_048_576)
        XCTAssertEqual(range?.end, 2_097_151)
        XCTAssertEqual(range?.count, 1_048_576)
        XCTAssertEqual(range?.total, 37_230_206)
    }

    func testLargerThan32Bits() {
        XCTAssertEqual(ContentRange("bytes 4999999999-5000000000/5000000001")?.total, 5_000_000_001)
    }

    func testUnknownSize() {
        let range = ContentRange("bytes 0-9/*")
        XCTAssertEqual(range?.count, 10)
        XCTAssertNil(range?.total)
    }

    func testRefusesTheRest() {
        for header in [nil, "", "bytes", "bytes */100", "bytes 5-4/100", "bytes 0-100/100", "bytes -5-9/100", "items 0-9/100", "bytes 0-9",
                       "bytes 0-9223372036854775807/*"] {
            XCTAssertNil(ContentRange(header), header ?? "nil")
        }
    }

    /// Only the biggest sizes carry X's best sound themselves.
    func testWhoseOwnSoundIsTheBest() {
        let base = URL(string: "https://e.com/a.jpg")!
        func url(_ bitrate: Int) -> URL { URL(string: "https://e.com/\(bitrate)")! }
        let variants = [256_000, 832_000, 2_176_000].map { XVideoVariant(url: url($0), bitrate: $0, contentType: "video/mp4") }
        let media = XMedia(id: "1", type: .video, url: base, width: 1, height: 1, variants: variants)
        XCTAssertTrue(media.hasBestSound(url(2_176_000)))
        XCTAssertFalse(media.hasBestSound(url(832_000)))
        XCTAssertFalse(media.hasBestSound(url(256_000)))
        XCTAssertFalse(media.hasBestSound(base))
    }
}
