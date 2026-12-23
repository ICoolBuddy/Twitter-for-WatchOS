import XCTest
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import XKit

/// Findings of the 1.1.2 review (2026-12-23), each reproduced before it was fixed.
final class Review112Tests: XCTestCase {
    func t(_ id: String, _ re: String? = nil) -> String {
        #"{"__typename":"Tweet","rest_id":"\#(id)","core":{"user_results":{"result":{"__typename":"User","rest_id":"1","legacy":{"screen_name":"a","name":"a"}}}},"legacy":{"full_text":"x\#(id)"\#(re.map { #","in_reply_to_status_id_str":"\#($0)""# } ?? "")}}"#
    }
    let tomb = #"{"__typename":"TweetTombstone","tombstone":{"text":{"text":"This post is unavailable."}}}"#
    func ic(_ r: String) -> String { #"{"itemType":"TimelineTweet","tweet_results":{"result":\#(r)}}"# }
    func entry(_ id: String, _ r: String) -> String { #"{"entryId":"\#(id)","content":{"entryType":"TimelineTimelineItem","itemContent":\#(ic(r))}}"# }
    func module(_ id: String, _ rs: [String]) -> String {
        #"{"entryId":"\#(id)","content":{"entryType":"TimelineTimelineModule","items":[\#(rs.map { #"{"item":{"itemContent":\#(ic($0))}}"# }.joined(separator: ","))]}}"# }
    func page(_ e: [String]) throws -> JSON {
        try JSON(data: Data(#"{"data":{"t":{"instructions":[{"type":"TimelineAddEntries","entries":[\#(e.joined(separator: ","))]}]}}}"#.utf8)) }

    /// The parser's own comment: "The same ancestor can arrive standalone and inside a module".
    func testAncestorAloneAndInAModuleKeepsTheOpenedPost() throws {
        let p = XParser.thread(try page([entry("tweet-1", t("1")), module("conversationthread-1", [t("1"), t("100", "1"), t("101", "100")]),
                                         entry("tweet-102", t("102", "100"))]), focalId: "100")
        XCTAssertEqual(p.focal?.id, "100")
    }
    func testSinglePostThenItsThreadInOnePage() throws {
        let p = XParser.timeline(try page([entry("tweet-1", t("1")), module("home-conversation-1", [t("1"), t("2", "1")])]))
        XCTAssertTrue(p.items.flatMap(\.tweets).contains { $0.id == "2" })
    }
    func testConversationsUnderAnUnavailablePost() throws {
        let p = XParser.timeline(try page([module("home-conversation-1", [tomb, t("2", "1")]), module("home-conversation-3", [tomb, tomb, t("4", "3")])]))
        XCTAssertEqual(p.items.count, 2, "a conversation disappeared")
        for i in p.items { XCTAssertEqual(Set(i.tweets.map(\.id)).count, i.tweets.count, "same id twice in one row") }
    }

    // MARK: signer

    final class Site: HTTPTransport, @unchecked Sendable {
        let files: [String: String]; let slowScripts: Bool; let lock = NSLock(); var asked: [String] = []
        init(_ f: [String: String], dead: Bool = false) { files = f; slowScripts = dead }
        private func note(_ s: String) { lock.lock(); asked.append(s); lock.unlock() }
        func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
            let n = r.url!.lastPathComponent; note(n)
            if slowScripts, n.hasSuffix(".js") { throw URLError(.timedOut) }
            return (Data((files[n] ?? "").utf8), HTTPURLResponse(url: r.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }
    func html() throws -> String {
        // The fixture page (key + frames), with only an x-web script address.
        let v = try JSONDecoder().decode([TransactionTests.Vector].self, from: Fixtures.data("xclid_vectors.json"))[0]
        var h = try Fixtures.string(v.fixture)
        h = h.replacingOccurrences(of: "/x-web/", with: "/old/").replacingOccurrences(of: "ondemand.s", with: "gone")
        return h + #"<script src="https://abs.twimg.com/x-web/x-web/assets/entry0000.js"></script>"#
    }
    func testAWeakLinkReplacesAGoodKeyWithARememberedOne() async throws {
        let store = XSessionStore(keychain: KeychainStore(service: "t-\(UUID().uuidString)"), directory: nil)
        await store.setCredentials(XCredentials(authToken: "a", ct0: "b", twid: "u%3D2000"))
        let good = TransactionMaterial(verificationKey: "apq2SfoM1EWywcDsmgNQPSj3jOxdYOEh3+PaeD5ZUmrl3Nof03MzwPFtjNK+Tvo1", animationKey: "81ec7d100100",
                                       fetchedAt: Date(timeIntervalSinceNow: -3600), source: "x-web")
        await store.setMaterial(good)
        let page = try html()
        let provider = TransactionMaterialProvider(store: store, transport: Site(["home": page, "embed": page], dead: true))
        let m = try? await provider.material(force: true)
        let now = await store.material?.source
        // and the iPhone's working key cannot repair it, being older
        await SyncPayload(command: .update, material: good).apply(to: store)
        let after = await store.material?.source
        XCTAssertEqual(after, "x-web")
    }
    func testAnAppUpdateBringsItsSignerIndices() async throws {
        for (name, date) in [("stored by 1.1.2", "2026-12-20T07:25:54Z"), ("renewed since", "2026-12-22T10:00:00Z")] {
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var stored = EndpointConfig.bundled; stored.signer = SignerInfo(indices: [35, 42, 37, 10], source: "x-web"); stored.updatedAt = date
            try stored.encoded().write(to: dir.appendingPathComponent("endpoints.json"))
            let s = XSessionStore(keychain: KeychainStore(service: "t-\(UUID().uuidString)"), directory: dir)
            let i = await s.config.signer?.indices ?? []
            XCTAssertEqual(i, [47, 0, 20, 37], name)
        }
    }
    /// The signer chunk is also named by an earlier script: does it still jump the queue?
    func testSignerNamedEarlierStillJumpsTheQueue() async throws {
        let fill = (0..<30).map { String(format: "\"./filler%02d.js\"", $0) }
        let files = ["entry0000.js": "[" + fill.joined(separator: ",") + #","./c419e3e60c23b.js"];import"./startup-dynamic-cc7.js""#,
                     "startup-dynamic-cc7.js": #"import(`./c419e3e60c23b.js`).then(e=>e.default())"#,
                     "c419e3e60c23b.js": "f(t[47],16),g(t[0],16)*h(t[20],16)*k(t[37],16)"]
        var f = TransactionMaterialFetcher(transport: Site(files), credentials: nil, config: .bundled); f.maxChunkScans = 25
        let r = try await f.scanXWeb(scripts: ["https://abs.twimg.com/x-web/x-web/assets/entry0000.js"])
        XCTAssertNotNil(r)
    }
    // MARK: client

    /// Answers every request with the same body.
    final class Always: HTTPTransport, @unchecked Sendable {
        let body: String; let lock = NSLock(); private(set) var sent = 0
        init(_ body: String) { self.body = body }
        private func count() { lock.lock(); sent += 1; lock.unlock() }
        func send(_ r: URLRequest) async throws -> (Data, HTTPURLResponse) {
            count()
            return (Data(body.utf8), HTTPURLResponse(url: r.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }
    let a = XCredentials(authToken: String(repeating: "a", count: 40), ct0: String(repeating: "b", count: 64), twid: "u%3D111")
    let b = XCredentials(authToken: String(repeating: "c", count: 40), ct0: String(repeating: "d", count: 64), twid: "u%3D222")
    func store() async -> XSessionStore {
        let s = XSessionStore(keychain: KeychainStore(service: "t-\(UUID().uuidString)"), directory: nil)
        _ = await s.upsertAccount(b, user: nil)
        _ = await s.upsertAccount(a, user: nil)
        return s
    }

    /// Tapped as one account while the store already switched to another: nothing is sent.
    func testAClientNeverActsForAnotherAccount() async {
        let s = await store(), net = Always(#"{"data":{"favorite_tweet":"Done"}}"#)
        await s.setActiveAccount("111")
        let client = LiveXClient(store: s, account: "111", transport: net, limiter: RateLimiter(minimumGap: 0))
        try? await client.setLiked(true, tweetId: "1")
        XCTAssertEqual(net.sent, 1)
        await s.setActiveAccount("222")
        do { try await client.setLiked(true, tweetId: "2"); XCTFail("sent as the other account") }
        catch { XCTAssertEqual(error as? XError, .accountChanged) }
        XCTAssertEqual(net.sent, 1)
    }

    /// X created the post but the answer is not readable: never "failed".
    func testACreatedPostIsNotAFailure() async throws {
        let s = await store()
        for body in [#"{"data":{"create_tweet":{"tweet_results":{"result":{"rest_id":"5"}}}}}"#,
                     #"{"data":{"create_tweet":{"tweet_results":{"result":{"rest_id":"5"}}}},"errors":[{"message":"partial"}]}"#] {
            let client = LiveXClient(store: s, transport: Always(body), limiter: RateLimiter(minimumGap: 0))
            _ = try await client.createTweet(text: "x", replyTo: nil)
        }
        let none = LiveXClient(store: s, transport: Always(#"{"data":{"create_tweet":{"tweet_results":{}}}}"#), limiter: RateLimiter(minimumGap: 0))
        do { _ = try await none.createTweet(text: "x", replyTo: nil); XCTFail("no post in the answer") } catch {}
    }

    func testAThreadAnswerWithoutAListIsAnError() async {
        let client = LiveXClient(store: await store(), transport: Always(#"{"data":{"renamed":{"x":1}}}"#), limiter: RateLimiter(minimumGap: 0))
        do { _ = try await client.tweetDetail(id: "1", cursor: nil); XCTFail("shown as a post without replies") } catch {}
    }

    /// The length badge: read from X, kept in stored posts, and absent in ones stored before.
    func testAVideoKeepsItsLength() throws {
        let raw = #"{"id_str":"1","type":"video","media_url_https":"https://pbs.twimg.com/media/a.jpg","video_info":{"duration_millis":34500,"variants":[]}}"#
        let media = try XCTUnwrap(XParser.media(try JSONDecoder().decode(JSON.self, from: Data(raw.utf8))))
        XCTAssertEqual(media.duration, 34.5)
        XCTAssertEqual(try JSONDecoder().decode(XMedia.self, from: JSONEncoder().encode(media)).duration, 34.5)
        let old = #"{"id":"1","type":"video","url":"https://pbs.twimg.com/media/a.jpg"}"#
        XCTAssertNil(try JSONDecoder().decode(XMedia.self, from: Data(old.utf8)).duration)
    }
}
