import XCTest
@testable import XKit
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Regressions fixed for 1.0 (review of 2026-12-20).
final class Release1FixTests: XCTestCase {
    private func creds(_ c: String, _ id: String) -> XCredentials {
        XCredentials(authToken: String(repeating: c, count: 40), ct0: String(repeating: "e", count: 64),
                     twid: "u%3D\(id)")
    }

    private func makeStore() async -> XSessionStore {
        let store = XSessionStore(keychain: KeychainStore(service: "test-\(UUID().uuidString)"), directory: nil)
        _ = await store.upsertAccount(creds("a", "111"), user: nil)
        _ = await store.upsertAccount(creds("c", "222"), user: nil)
        await store.setActiveAccount("111")
        return store
    }

    /// Code 88 on a 200 or a 403 is a rate limit: the next call must not reach X.
    func testBodyRateLimitBlocksTheNextRequest() async throws {
        for status in [200, 403] {
            let store = await makeStore()
            let reset = Date().addingTimeInterval(600).timeIntervalSince1970.rounded()
            let body = Data(#"{"data":{},"errors":[{"code":88,"message":"Rate limit exceeded"}]}"#.utf8)
            let stub = StubTransport([.init(status: status, body: body,
                                            headers: ["x-rate-limit-reset": String(Int(reset))])])
            let client = LiveXClient(store: store, transport: stub, log: RequestLog(),
                                     limiter: RateLimiter(minimumGap: 0))
            for _ in 0..<2 {
                do {
                    _ = try await client.badgeCounts()
                    XCTFail("\(status): expected a rate limit")
                } catch {
                    guard case XError.rateLimited = error else { XCTFail("\(status): \(error)"); continue }
                }
            }
            XCTAssertEqual(stub.requests.count, 1, "status \(status)")
        }
    }

    /// A 403 without an X error (Cloudflare page, `{}`, nothing) is worth a retry, not an
    /// endpoint update.
    func testEdgeRefusalIsNotAnEndpointChange() async throws {
        for body in ["", "{}", "<html><title>Attention Required! | Cloudflare</title></html>"] {
            let store = await makeStore()
            let stub = StubTransport([.init(status: 403, body: Data(body.utf8))])
            let client = LiveXClient(store: store, transport: stub, log: RequestLog(),
                                     limiter: RateLimiter(minimumGap: 0))
            do {
                _ = try await client.badgeCounts()
                XCTFail("expected an error")
            } catch {
                XCTAssertEqual(error as? XError, .refused, body)
            }
        }
    }

    /// Switches the account while the request is in flight, then answers "not logged in".
    private final class SwitchingTransport: HTTPTransport, @unchecked Sendable {
        let store: XSessionStore
        init(_ store: XSessionStore) { self.store = store }
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            await store.setActiveAccount("222")
            let body = #"{"data":{"viewer_v2":{}},"errors":[{"code":32,"message":"Not authenticated"}]}"#
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200,
                                                     httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
    }

    func testLateUnauthorizedDoesNotExpireTheNewAccount() async throws {
        let store = await makeStore()
        let client = LiveXClient(store: store, transport: SwitchingTransport(store), log: RequestLog(),
                                 limiter: RateLimiter(minimumGap: 0))
        do { _ = try await client.badgeCounts(); XCTFail("expected an error") } catch {}
        let active = await store.activeAccountId
        let expired = await store.sessionExpired
        XCTAssertEqual(active, "222")
        XCTAssertFalse(expired)
    }

    /// Refuses once, then answers.
    private final class StrayRefusal: HTTPTransport, @unchecked Sendable {
        var refuses = true
        func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let body = refuses ? #"{"data":{},"errors":[{"code":32,"message":"Not authenticated"}]}"# : #"{"data":{"viewer_v2":{}}}"#
            return (Data(body.utf8), HTTPURLResponse(url: request.url!, statusCode: 200,
                                                     httpVersion: "HTTP/1.1", headerFields: nil)!)
        }
    }

    func testAnAnswerEndsAStrayExpiry() async throws {
        let store = await makeStore()
        let transport = StrayRefusal()
        let client = LiveXClient(store: store, transport: transport, log: RequestLog(), limiter: RateLimiter(minimumGap: 0))
        _ = try? await client.badgeCounts()
        let refused = await store.sessionExpired
        XCTAssertTrue(refused)
        transport.refuses = false
        _ = try? await client.badgeCounts()
        let expired = await store.sessionExpired
        XCTAssertFalse(expired)
    }

    /// The Watch's account was removed on the iPhone: follow the iPhone's active one.
    func testRemovedActiveAccountFallsBackToTheSendersChoice() async {
        let store = await makeStore()
        let b = XAccount(credentials: creds("c", "222")), c = XAccount(credentials: creds("d", "333"))
        await SyncPayload(command: .update, accounts: [b, c], activeAccountId: "333").apply(to: store)
        let active = await store.activeAccountId
        XCTAssertEqual(active, "333")
    }

    /// While it still exists, the Watch's own choice wins.
    func testOwnActiveAccountIsKept() async {
        let store = await makeStore()
        let a = XAccount(credentials: creds("a", "111")), b = XAccount(credentials: creds("c", "222"))
        await SyncPayload(command: .update, accounts: [a, b], activeAccountId: "222").apply(to: store)
        let active = await store.activeAccountId
        XCTAssertEqual(active, "111")
    }

    func testAgoWording() {
        let now = Date()
        XCTAssertEqual(RelativeTime.ago(now.addingTimeInterval(-3), now: now), "just now")
        XCTAssertEqual(RelativeTime.ago(now.addingTimeInterval(-300), now: now), "5m ago")
        XCTAssertTrue(RelativeTime.ago(now.addingTimeInterval(-30 * 86_400), now: now).hasPrefix("on "))
    }

    /// The measured speed outlives the transfer, which the live readout does not.
    func testSustainedSpeedSurvivesAPause() {
        let monitor = TransferMonitor()
        XCTAssertNil(monitor.sustainedBytesPerSecond())
        let id = monitor.begin()
        monitor.add(500_000, to: id)
        monitor.end(id)
        XCTAssertNotNil(monitor.sustainedBytesPerSecond())
        XCTAssertNil(monitor.sustainedBytesPerSecond(maxAge: -1))
    }

    /// Two overlapping 5 s photos of 100 KB: 40 KB/s, not the 130+ KB/s of a 1.5 s window.
    func testSlowTransfersAreNotMeasuredAsFast() throws {
        let monitor = TransferMonitor()
        monitor.record(bytes: 100_000, over: 5)
        XCTAssertEqual(try XCTUnwrap(monitor.sustainedBytesPerSecond()), 20_000, accuracy: 500)
        monitor.record(bytes: 100_000, over: 5)
        XCTAssertEqual(try XCTUnwrap(monitor.sustainedBytesPerSecond()), 40_000, accuracy: 1_000)
    }

    /// A burst of JSON right after a slow photo says nothing new about the link.
    func testABurstDoesNotReplaceAMeasuredPhoto() throws {
        let monitor = TransferMonitor()
        monitor.record(bytes: 100_000, over: 5)
        let id = monitor.begin()
        monitor.add(50_000, to: id)
        monitor.end(id)
        XCTAssertEqual(try XCTUnwrap(monitor.sustainedBytesPerSecond()), 20_000, accuracy: 500)
    }

    func testFileNamesAreNotLinks() {
        XCTAssertEqual(PostLength.weightedLength(of: "see main.swift"), 14)
        XCTAssertEqual(PostLength.weightedLength(of: "see example.com"), 27)
        XCTAssertEqual(PostLength.weightedLength(of: "see https://example.com/a.json"), 27)
    }

    func testOnlyTheQuotedPostsOwnLinkIsHidden() {
        XCTAssertTrue(XParser.isStatusLink("https://twitter.com/b/status/200", id: "200"))
        XCTAssertTrue(XParser.isStatusLink("https://x.com/b/status/200/photo/1", id: "200"))
        XCTAssertFalse(XParser.isStatusLink("https://x.com/b/status/2001", id: "200"))
        XCTAssertFalse(XParser.isStatusLink("https://example.com/?u=https://x.com/b/status/200", id: "200"))
    }

    /// The Watch's clock set back an hour must not put every request to sleep for an hour.
    func testAClockSetBackDoesNotStallRequests() async throws {
        let limiter = RateLimiter(minimumGap: 0.01)
        let now = Date()
        try await limiter.acquire(now: now)
        let start = Date()
        try await limiter.acquire(now: now.addingTimeInterval(-3600))
        XCTAssertLessThan(Date().timeIntervalSince(start), 5)
    }

    /// Thread and first post share a row, so that one replaces the other.
    func testAThreadKeepsTheRowOfItsFirstPost() throws {
        let items = XParser.timeline(MockData.json("home_timeline")).items
        guard let tweet = items.lazy.compactMap({ item -> XTweet? in
            if case .tweet(let t) = item { return t } else { return nil }
        }).first else { throw XCTSkip("no single post in the fixture") }
        XCTAssertEqual(TimelineItem.tweet(tweet).id, TimelineItem.conversation([tweet]).id)
    }
}
