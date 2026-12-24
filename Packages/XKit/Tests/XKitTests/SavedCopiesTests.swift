import XCTest
@testable import XKit

/// The iPhone's copy of the Watch's saved posts: what a new list may and may not change.
final class SavedCopiesTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_800_000_000)

    private func post(_ id: String, saved: TimeInterval = 0, media: [XMediaType] = [], files: [String] = [],
                      video: String? = nil) -> SavedPost {
        let url = URL(string: "https://example.com/a.jpg")!
        let author = XUser(id: "1", name: "Ada", screenName: "ada")
        let tweet = XTweet(id: id, text: "Post \(id)", author: author, media: media.enumerated().map {
            XMedia(id: "\(id)-\($0.offset)", type: $0.element, url: url, width: 4, height: 3)
        })
        return SavedPost(tweet: tweet, savedAt: start + saved, avatarFile: "avatar-\(id).jpg",
                         mediaFiles: files, videoFile: video)
    }

    private func index(_ posts: [SavedPost], removed: [String] = [], at: TimeInterval) -> SavedIndex {
        SavedIndex(posts: posts, removed: removed, sentAt: start + at)
    }

    func testNewestFirstAndAsksForItsFiles() {
        var copies = SavedCopies()
        copies.apply(index([post("1"), post("2", saved: 5, media: [.photo], files: ["img-2-0.jpg"])], at: 10))
        XCTAssertEqual(copies.posts.map(\.id), ["2", "1"])
        XCTAssertEqual(copies.missing(having: ["avatar-2.jpg"]), ["img-2-0.jpg", "avatar-1.jpg"])
        XCTAssertEqual(copies.missing(having: copies.files), [])
    }

    func testAnEmptyWatchRemovesNothing() {
        var copies = SavedCopies()
        copies.apply(index([post("1"), post("2")], at: 10))
        copies.apply(index([], at: 20))
        XCTAssertEqual(copies.posts.count, 2)
    }

    func testRemovedOnTheWatchGoesHereToo() {
        var copies = SavedCopies()
        copies.apply(index([post("1"), post("2")], at: 10))
        copies.apply(index([post("2")], removed: ["1"], at: 20))
        XCTAssertEqual(copies.posts.map(\.id), ["2"])
        XCTAssertFalse(copies.files.contains("avatar-1.jpg"))
    }

    func testAnOlderListIsIgnored() {
        var copies = SavedCopies()
        copies.apply(index([post("1")], at: 20))
        XCTAssertFalse(copies.apply(index([post("2")], removed: ["1"], at: 10)))
        XCTAssertEqual(copies.posts.map(\.id), ["1"])
    }

    func testRemovedHereStaysAwayUntilSavedAgain() {
        var copies = SavedCopies()
        copies.apply(index([post("1")], at: 10))
        copies.remove("1", at: start + 15)
        copies.apply(index([post("1")], at: 20))
        XCTAssertTrue(copies.posts.isEmpty)
        copies.apply(index([post("1", saved: 30)], at: 31))
        XCTAssertEqual(copies.posts.map(\.id), ["1"])
    }

    func testAFileTheWatchLostIsKept() {
        var copies = SavedCopies()
        copies.apply(index([post("1", media: [.photo, .video], files: ["img-1-0.jpg", ""], video: "video-1.mp4")], at: 10))
        copies.apply(index([post("1", media: [.photo, .video], files: ["", ""])], at: 20))
        XCTAssertEqual(copies.posts[0].file(at: 0), "img-1-0.jpg")
        XCTAssertEqual(copies.posts[0].file(at: 1), "video-1.mp4")
    }

    func testFilesOfASecondVideo() {
        let two = post("1", media: [.video, .gif], files: ["", "video-1-1.mp4"], video: "video-1.mp4")
        XCTAssertEqual(two.file(at: 0), "video-1.mp4")
        XCTAssertEqual(two.file(at: 1), "video-1-1.mp4")
        XCTAssertNil(two.poster(at: 0))
        XCTAssertEqual(two.poster(at: 1), "poster-1-1.jpg")
        XCTAssertTrue(two.possibleFiles.contains("poster-1-1.jpg"))
    }

    func testTheSharpestFileOfAVideo() {
        func video(_ rates: [Int]) -> SavedPost {
            var p = post("1", media: [.photo, .video], files: ["img-1-0.jpg", ""], video: "video-1.mp4")
            p.tweet.media[1].variants = rates.map {
                XVideoVariant(url: URL(string: "https://example.com/\($0).mp4")!, bitrate: $0, contentType: "video/mp4")
            } + [XVideoVariant(url: URL(string: "https://example.com/a.m3u8")!, bitrate: nil, contentType: "application/x-mpegURL")]
            return p
        }
        let sharp = video([832_000, 256_000, 10_368_000, 2_176_000]).sharperVideos
        XCTAssertEqual(sharp.map(\.name), ["hd-1-1.mp4"])
        XCTAssertEqual(sharp.map(\.url.lastPathComponent), ["10368000.mp4"])
        // The Watch already has the only file there is.
        XCTAssertEqual(video([256_000]).sharperVideos, [])
        XCTAssertEqual(video([]).sharperVideos, [])
        // Never asked of the Watch.
        XCTAssertFalse(video([256_000, 832_000]).possibleFiles.contains("hd-1-1.mp4"))
    }

    func testAnUnreadablePostDoesNotCostTheOthers() throws {
        let good = try JSONSerialization.jsonObject(with: JSONEncoder().encode(index([post("1")], removed: ["9"], at: 10)))
        var dict = try XCTUnwrap(good as? [String: Any])
        dict["posts"] = [["nonsense": true]] + (try XCTUnwrap(dict["posts"] as? [Any]))
        let read = try JSONDecoder().decode(SavedIndex.self, from: JSONSerialization.data(withJSONObject: dict))
        XCTAssertEqual(read.posts.map(\.id), ["1"])
        XCTAssertEqual(read.removed, ["9"])
    }
}
