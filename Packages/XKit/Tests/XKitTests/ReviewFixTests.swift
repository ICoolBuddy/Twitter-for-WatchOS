import XCTest
@testable import XKit

/// Regression tests for the 2026-11-17 review fixes (text slicing, quote links).
final class ReviewFixTests: XCTestCase {

    private func tweet(_ body: String) throws -> XTweet {
        let json = try JSON(data: Data(#"""
        {"__typename":"Tweet","rest_id":"100",
         "core":{"user_results":{"result":{"__typename":"User","rest_id":"1",
           "core":{"screen_name":"a","name":"A"}}}},
         \#(body)}
        """#.utf8))
        return try XCTUnwrap(XParser.tweet(json))
    }

    /// `display_text_range` counted on the unescaped text must not cut the tail
    /// of a post that contains `&`.
    func testEscapedTextIsNotTruncated() throws {
        // "Tom & Jerry rule" = 16 characters unescaped (21 escaped).
        let t = try tweet(#""full_text":"Tom &amp; Jerry rule","display_text_range":[0,16]"#)
        XCTAssertEqual(t.text, "Tom & Jerry rule")
    }

    /// A reply's leading @mention is still stripped after decoding first.
    func testReplyMentionStillStripped() throws {
        let t = try tweet(#""full_text":"@bob fish &amp; chips","display_text_range":[5,20]"#)
        XCTAssertEqual(t.text, "fish & chips")
    }

    /// The quoted post is shown as a card: its permalink leaves the text.
    func testQuotePermalinkRemoved() throws {
        let t = try tweet(#"""
        "full_text":"So true https://t.co/QUOTE",
        "entities":{"urls":[{"url":"https://t.co/QUOTE",
          "expanded_url":"https://x.com/b/status/200"}]},
        "quoted_status_permalink":{"url":"https://t.co/QUOTE"},
        "quoted_status_result":{"result":{"__typename":"Tweet","rest_id":"200",
          "core":{"user_results":{"result":{"__typename":"User","rest_id":"2",
            "core":{"screen_name":"b","name":"B"}}}},
          "full_text":"Original"}}
        """#)
        XCTAssertEqual(t.text, "So true")
        XCTAssertEqual(t.quotedTweet?.value.text, "Original")
    }

    /// Other links are still expanded.
    func testOtherLinksExpanded() throws {
        let t = try tweet(#"""
        "full_text":"Read https://t.co/L",
        "entities":{"urls":[{"url":"https://t.co/L","expanded_url":"https://example.com/a"}]}
        """#)
        XCTAssertEqual(t.text, "Read https://example.com/a")
    }

    func testForbiddenSuggestsEndpointRefresh() {
        XCTAssertEqual(XError.forbidden("").recovery, .refreshEndpoints)
        XCTAssertEqual(XError.unauthorized.recovery, .relogin)
    }

    // MARK: Body-level GraphQL errors (2026-11-20 review, net-1/-3/-5)

    /// `ViewerBadgeCounts` answers 200 with an auth error and `data: {viewer_v2: {}}`.
    /// That must be an auth failure, not "zero notifications".
    func testAuthCodeWithDataIsUnauthorized() {
        let e = XError.graphQLBodyError(codes: [32], messages: ["Could not authenticate you."],
                                        hasData: true, isMutation: false)
        XCTAssertEqual(e, .unauthorized)
    }

    /// 89/215 describe *this request's* auth data, not the account's session: expiring
    /// the session for them made the app flip between logged out and logged in.
    func testRequestAuthCodesDoNotExpireTheSession() {
        XCTAssertNotEqual(XError.graphQLBodyError(codes: [89], messages: ["invalid token"],
                                                  hasData: false, isMutation: false), .unauthorized)
        XCTAssertNotEqual(XError.graphQLBodyError(codes: [215], messages: ["bad auth"],
                                                  hasData: false, isMutation: false), .unauthorized)
    }

    func testNamedSchemaCodeSuggestsEndpointRefresh() {
        let e = XError.graphQLBodyError(codes: [], names: ["GRAPHQL_VALIDATION_FAILED"],
                                        messages: ["must be defined"], hasData: true, isMutation: false)
        XCTAssertNotNil(e)
        XCTAssertEqual(e?.recovery, .refreshEndpoints)
    }

    func testRateLimitCode88() {
        let e = XError.graphQLBodyError(codes: [88], messages: ["Rate limit exceeded"],
                                        hasData: false, isMutation: false)
        XCTAssertEqual(e, .rateLimited(until: nil))
        XCTAssertEqual(e?.recovery, .wait)
    }

    func testSchemaCodeSuggestsEndpointRefresh() {
        let e = XError.graphQLBodyError(codes: [336], messages: ["schema"],
                                        hasData: false, isMutation: false)
        XCTAssertNotNil(e)
        XCTAssertEqual(e?.recovery, .refreshEndpoints)
    }

    /// A mutation that reports an error did not do what was asked, even with data.
    func testMutationErrorWithDataFails() {
        let e = XError.graphQLBodyError(codes: [999], messages: ["nope"],
                                        hasData: true, isMutation: true)
        XCTAssertEqual(e, .graphQL(["nope"]))
    }

    /// Reads keep working through X's soft per-item errors.
    func testReadSoftErrorWithDataIsTolerated() {
        XCTAssertNil(XError.graphQLBodyError(codes: [999], messages: ["soft"],
                                             hasData: true, isMutation: false))
    }

    /// A cached post written by an older build (a field added since, or one renamed)
    /// must still decode: the saved-posts index and the offline caches are this
    /// format, and one missing key used to make every entry unreadable.
    func testCachedPostDecodesWithoutNewerFields() throws {
        let json = #"""
        {"id":"100","text":"hello","author":{"id":"1","name":"A","screenName":"a"},
         "media":[],"liked":false,"retweeted":false,"bookmarked":false}
        """#
        let tweet = try JSONDecoder().decode(XTweet.self, from: Data(json.utf8))
        XCTAssertEqual(tweet.id, "100")
        XCTAssertEqual(tweet.text, "hello")
        XCTAssertEqual(tweet.bookmarkCount, 0)
        XCTAssertEqual(tweet.author.screenName, "a")
    }

    func testCachedMediaDecodesWithoutKindOrSize() throws {
        let json = #"{"url":"https://pbs.twimg.com/media/a.jpg"}"#
        let media = try JSONDecoder().decode(XMedia.self, from: Data(json.utf8))
        XCTAssertEqual(media.type, .photo)
        XCTAssertEqual(media.width, 16)
        XCTAssertEqual(media.height, 9)
    }

    func testGraphQLBaseHostAllowList() {
        XCTAssertTrue(EndpointConfig.isAllowedGraphQLBase("https://x.com/i/api/graphql"))
        XCTAssertTrue(EndpointConfig.isAllowedGraphQLBase("https://api.x.com/graphql"))
        XCTAssertFalse(EndpointConfig.isAllowedGraphQLBase("http://x.com/i/api/graphql"))
        XCTAssertFalse(EndpointConfig.isAllowedGraphQLBase("https://evil.example/graphql"))
        var cfg = EndpointConfig.bundled
        let poisoned = EndpointConfig(updatedAt: "x", bearer: "", graphqlBase: "https://evil.example",
                                      operations: [:], featureValues: [:], signer: nil, legacySigner: nil)
        cfg = cfg.merging(poisoned)
        XCTAssertEqual(cfg.graphqlBase, EndpointConfig.bundled.graphqlBase)
    }

    func testRelativeTimeOldDate() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let old = now.addingTimeInterval(-30 * 86400)
        XCTAssertFalse(RelativeTime.short(old, now: now).isEmpty)
        XCTAssertEqual(RelativeTime.short(now.addingTimeInterval(-90), now: now), "1m")
    }

    /// Links read as on X, and a quoted post's own link still goes.
    func testLinksAreShownShort() throws {
        let t = try tweet(#"""
        "full_text":"Read https://t.co/L",
        "entities":{"urls":[{"url":"https://t.co/L","expanded_url":"https://example.com/a/very/long?utm_source=x",
          "display_url":"example.com/a/very/lon…"}]}
        """#)
        XCTAssertEqual(t.text, "Read example.com/a/very/lon…")
        let q = try tweet(#"""
        "full_text":"So true https://t.co/QUOTE",
        "entities":{"urls":[{"url":"https://t.co/QUOTE","expanded_url":"https://x.com/b/status/200",
          "display_url":"x.com/b/status/200"}]},
        "quoted_status_result":{"result":{"__typename":"Tweet","rest_id":"200",
          "core":{"user_results":{"result":{"__typename":"User","rest_id":"2",
            "core":{"screen_name":"b","name":"B"}}}},
          "full_text":"Original"}}
        """#)
        XCTAssertEqual(q.text, "So true")
    }

    func testOnlyThePinnedPostIsMarked() throws {
        let tweets = XParser.timeline(MockData.json("user_tweets")).tweets
        XCTAssertEqual(tweets.map { $0.isPinned == true }.filter { $0 }.count, 1)
        XCTAssertEqual(tweets.first { $0.isPinned == true }?.text, "Pinned post")
        let stored = try JSONDecoder().decode(XTweet.self, from: try JSONEncoder().encode(try XCTUnwrap(tweets.first)))
        XCTAssertEqual(stored.isPinned, tweets.first?.isPinned)
    }

    func testDatesOfAnotherYearSaySo() {
        var c = DateComponents(); c.year = 2026; c.month = 12; c.day = 24; c.hour = 12
        let now = Calendar.current.date(from: c)!
        func at(_ y: Int, _ m: Int, _ d: Int) -> Date {
            Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
        }
        XCTAssertTrue(RelativeTime.short(at(2023, 11, 16), now: now).hasSuffix("2023"))
        XCTAssertFalse(RelativeTime.short(at(2026, 1, 5), now: now).contains("2026"))
        XCTAssertFalse(RelativeTime.short(at(2026, 12, 24), now: at(2027, 1, 10)).contains("2026"))
        XCTAssertTrue(RelativeTime.ago(at(2023, 11, 16), now: now).hasPrefix("in "))
    }

    func testAFailedSendSaysWhatIsKnown() {
        XCTAssertEqual(XError.network("timed out").sendFailureText, XError.sendUnknownText)
        for e in [XError.notFound, .schemaChanged(""), .transactionRejected(""), .unauthorized] {
            XCTAssertTrue(e.sendFailureText.hasPrefix("Not sent."), "\(e)")
            XCTAssertFalse(e.localizedDescription.contains("below"))
        }
    }

    /// The Watch read X's newer endpoint list itself; the iPhone still has the old one.
    func testAnOlderEndpointListDoesNotUndoANewerOne() async throws {
        let store = XSessionStore(keychain: KeychainStore(service: "t-\(UUID().uuidString)"), directory: nil)
        var old = await store.config
        old.updatedAt = "2026-12-01T00:00:00Z"
        var mine = old
        mine.updatedAt = "2026-12-20T00:00:00Z"
        mine.operations["DeleteTweet"]?.queryId = "new-id"
        await store.setConfig(mine)
        await SyncPayload(command: .update, config: old).apply(to: store)
        var now = await store.config
        XCTAssertEqual(now.operations["DeleteTweet"]?.queryId, "new-id")
        XCTAssertEqual(now.updatedAt, mine.updatedAt)
        var newer = old
        newer.updatedAt = "2026-12-22T00:00:00Z"
        newer.operations["DeleteTweet"]?.queryId = "newer-id"
        await SyncPayload(command: .update, config: newer).apply(to: store)
        now = await store.config
        XCTAssertEqual(now.operations["DeleteTweet"]?.queryId, "newer-id")
    }
}
