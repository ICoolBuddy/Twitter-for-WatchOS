import XCTest
@testable import XKit

/// X's twitter-text config v3 weighted length. The URL, CJK, emoji and
/// normalization expectations match the published conformance vectors
/// (twitter-text `conformance/validate.yml`, WeightedTweetsWithDiscountedEmojiCounterTest).
final class PostLengthTests: XCTestCase {
    private func count(_ text: String) -> Int { PostLength.weightedLength(of: text) }

    func testLatinIsOnePerCharacter() {
        XCTAssertEqual(count(""), 0)
        XCTAssertEqual(count("Hello"), 5)
        XCTAssertEqual(count(String(repeating: "a", count: 280)), 280)
        XCTAssertEqual(count(String(repeating: "a", count: 281)), 281)
    }

    func testCJKIsTwoPerCharacter() {
        XCTAssertEqual(count("故人西辞黄鹤楼"), 14)
        XCTAssertEqual(count("こんにちは"), 10)
        XCTAssertEqual(count(String(repeating: "あ", count: 140)), 280)
        XCTAssertEqual(count(String(repeating: "あ", count: 141)), 282)
    }

    func testEmojiSequencesCountAsTwo() {
        XCTAssertEqual(count("😷👾😡🔥💩"), 10)
        XCTAssertEqual(count("👨‍👩‍👧‍👦"), 2)
        XCTAssertEqual(count("🙋🏽👨‍🎤"), 4)
        XCTAssertEqual(count("🇷🇴"), 2)
        XCTAssertEqual(count("1\u{20E3}"), 2)
        XCTAssertEqual(count("🏴󠁧󠁢󠁥󠁮󠁧󠁿"), 2)
        XCTAssertEqual(count("❤️"), 2)
        // Conformance: H + cat + BMP smiley + family = 1 + 2 + 2 + 2.
        XCTAssertEqual(count("H🐱☺👨‍👩‍👧‍👦"), 7)
    }

    func testEmojiSequenceAtLimit() {
        let families = String(repeating: "👨‍👩‍👧‍👦", count: 140)
        XCTAssertEqual(count(families), 280)
        XCTAssertEqual(count(families + "👨‍👩‍👧‍👦"), 282)
    }

    func testLinkCounts23() {
        XCTAssertEqual(count("http://test.co"), 23)
        XCTAssertEqual(count("Hi http://test.co"), 26)
        XCTAssertEqual(count("https://example.com/path/to/resource?search=foo&lang=en"), 23)
        XCTAssertEqual(count("example.com"), 23)
        XCTAssertEqual(count("www.example.com/a/b"), 23)
        XCTAssertEqual(count("https://en.wikipedia.org/wiki/Primer_(film)"), 23)
        XCTAssertEqual(count("https://example.com/path?x=1,"), 24)   // URL 23 + the comma outside it
        XCTAssertEqual(count("example.com, ok"), 23 + 2 + 2)
        XCTAssertEqual(count("see (https://example.com/a)."), 4 + 1 + 23 + 2)
    }

    func testEmailIsNotALink() {
        XCTAssertEqual(count("foo@example.com"), 15)
    }

    func testTenLinksConformance() {
        let text = Array(repeating: "https://www.twitter.com/aloha", count: 10).joined(separator: " ") + " "
        XCTAssertEqual(count(text), 240)
    }

    func testLinkPlusTextAtLimit() {
        XCTAssertEqual(count(String(repeating: "a", count: 256) + " https://x.co"), 280)
        XCTAssertEqual(count(String(repeating: "a", count: 257) + " https://x.co"), 281)
    }

    func testCombiningMarksFollowNFC() {
        XCTAssertEqual(count("e\u{0301}"), 1)                 // composed é
        XCTAssertEqual(count("A\u{0301}B"), 2)                // conformance: 2 after NFC
        XCTAssertEqual(count("A\u{FB2C}"), 4)                 // conformance: expands to 4 scalars
    }
}
