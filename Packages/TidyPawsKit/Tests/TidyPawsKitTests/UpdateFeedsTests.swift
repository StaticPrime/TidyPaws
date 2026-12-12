import Foundation
import Testing
@testable import TidyPawsKit

/// A stand-in for the network: answers each request with what it's given, and remembers what was asked.
final class PretendServer: UpdateFetching, @unchecked Sendable {
    struct Answer {
        var status: Int
        var body: Data = Data()
        var etag: String?
    }

    struct Offline: Error {}

    private let lock = NSLock()
    private var answers: [Answer?] = []
    private var asked: [URLRequest] = []

    /// Queues answers in order; nil is the network being down.
    func answer(_ answer: Answer?) { lock.withLock { answers.append(answer) } }

    var requests: [URLRequest] { lock.withLock { asked } }

    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let next: Answer?? = lock.withLock {
            asked.append(request)
            return answers.isEmpty ? .some(nil) : answers.removeFirst()
        }
        guard let answer = next ?? nil else { throw Offline() }
        var headers: [String: String] = [:]
        if let etag = answer.etag { headers["ETag"] = etag }
        let response = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: "HTTP/1.1",
                                       headerFields: headers)!
        return (answer.body, response)
    }

    func download(_ request: URLRequest, to destination: URL) async throws -> HTTPURLResponse {
        let (data, response) = try await fetch(request)
        try data.write(to: destination)
        return response
    }
}

/// Fetching Sparkle feeds and Homebrew's catalog, at most daily and only when it changed, without going online.
struct UpdateFeedsTests {
    static let t0 = Date(timeIntervalSince1970: 1_765_400_000)
    static let hour: TimeInterval = 60 * 60

    /// A clock tests move by hand.
    final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var time: Date
        init(_ time: Date) { self.time = time }
        var now: Date { lock.withLock { time } }
        func advance(_ seconds: TimeInterval) { lock.withLock { time.addTimeInterval(seconds) } }
    }

    static func store(_ fixture: Fixture, _ server: PretendServer, _ clock: Clock) -> CaskCatalogStore {
        CaskCatalogStore(folder: fixture.root + "/Updater", fetcher: server, now: { clock.now })
    }

    @Test("a feed is asked for at its own address, as is, and read")
    func appcast() async throws {
        let server = PretendServer()
        server.answer(.init(status: 200, body: AppcastTests.feed))
        let feed = SparkleFeed(url: URL(string: "https://example.com/appcast.xml?channel=default")!)
        let appcast = try await AppcastFetcher(fetcher: server).appcast(for: feed)
        #expect(appcast.items.count == 4)
        let request = try #require(server.requests.first)
        #expect(request.url == feed.url, "nothing about the Mac is added")
        #expect(request.httpMethod == "GET")
        #expect(request.cachePolicy == .reloadIgnoringLocalCacheData)
    }

    @Test("a feed the server won't give is an error")
    func appcastMissing() async {
        let server = PretendServer()
        server.answer(.init(status: 404))
        let feed = SparkleFeed(url: URL(string: "https://example.com/appcast.xml")!)
        await #expect(throws: FetchProblem.status(404)) { try await AppcastFetcher(fetcher: server).appcast(for: feed) }
    }

    @Test("the catalog is fetched once, kept with its ETag, and not asked for again within a day")
    func daily() async throws {
        let fixture = try Fixture()
        let server = PretendServer()
        let clock = Clock(Self.t0)
        let store = Self.store(fixture, server, clock)
        server.answer(.init(status: 200, body: CaskFixture.json, etag: "\"one\""))

        let first = try await store.catalog()
        #expect(first.casks.count == 7)
        #expect(server.requests.count == 1)
        #expect(server.requests[0].url == CaskCatalog.url)
        #expect(server.requests[0].value(forHTTPHeaderField: "If-None-Match") == nil, "there's nothing to compare yet")
        #expect(store.state() == CaskCatalogStore.State(etag: "\"one\"", checkedAt: Self.t0))
        #expect(store.keptCatalog()?.casks.count == 7)

        clock.advance(23 * Self.hour)
        #expect(try await store.catalog().casks.count == 7)
        #expect(server.requests.count == 1, "less than a day later, the kept copy is used")
    }

    @Test("a day later it's asked for only if changed, and an unchanged answer keeps the copy for another day")
    func notModified() async throws {
        let fixture = try Fixture()
        let server = PretendServer()
        let clock = Clock(Self.t0)
        let store = Self.store(fixture, server, clock)
        server.answer(.init(status: 200, body: CaskFixture.json, etag: "\"one\""))
        _ = try await store.catalog()

        clock.advance(25 * Self.hour)
        server.answer(.init(status: 304))
        #expect(try await store.catalog().casks.count == 7)
        #expect(server.requests.count == 2)
        #expect(server.requests[1].value(forHTTPHeaderField: "If-None-Match") == "\"one\"")
        #expect(store.state() == CaskCatalogStore.State(etag: "\"one\"", checkedAt: Self.t0.addingTimeInterval(25 * Self.hour)))

        clock.advance(Self.hour)
        _ = try await store.catalog()
        #expect(server.requests.count == 2)
    }

    @Test("a changed catalog replaces the copy and its ETag")
    func changed() async throws {
        let fixture = try Fixture()
        let server = PretendServer()
        let clock = Clock(Self.t0)
        let store = Self.store(fixture, server, clock)
        server.answer(.init(status: 200, body: CaskFixture.json, etag: "\"one\""))
        _ = try await store.catalog()

        clock.advance(2 * CaskCatalogStore.day)
        let smaller = Data(#"[{"token": "only", "version": "1.0", "artifacts": [{"app": ["Only.app"]}]}]"#.utf8)
        server.answer(.init(status: 200, body: smaller, etag: "\"two\""))
        #expect(try await store.catalog().casks.map(\.token) == ["only"])
        #expect(store.state().etag == "\"two\"")
        #expect(store.keptCatalog()?.casks.map(\.token) == ["only"])
    }

    @Test("when Homebrew can't be reached or answers oddly, the copy kept is used; with none, it's an error")
    func offline() async throws {
        let fixture = try Fixture()
        let server = PretendServer()
        let clock = Clock(Self.t0)
        let store = Self.store(fixture, server, clock)
        await #expect(throws: PretendServer.Offline.self) { try await store.catalog() }

        server.answer(.init(status: 200, body: CaskFixture.json, etag: "\"one\""))
        _ = try await store.catalog()
        clock.advance(2 * CaskCatalogStore.day)
        server.answer(nil)
        #expect(try await store.catalog().casks.count == 7)
        server.answer(.init(status: 500))
        #expect(try await store.catalog().casks.count == 7)
        server.answer(.init(status: 200, body: Data("<html>busy</html>".utf8)))
        #expect(try await store.catalog().casks.count == 7, "a broken answer doesn't replace a good copy")
        #expect(store.state().checkedAt == Self.t0, "none of those count as Homebrew answering")
    }

    @Test("a clock set back past the last answer makes a check due at once")
    func clockSetBack() {
        let state = CaskCatalogStore.State(etag: "\"one\"", checkedAt: Self.t0)
        let url = CaskCatalog.url
        #expect(CaskCatalogStore.request(url: url, state: state, hasCopy: true, now: Self.t0.addingTimeInterval(Self.hour)) == nil)
        #expect(CaskCatalogStore.request(url: url, state: state, hasCopy: true, now: Self.t0.addingTimeInterval(-Self.hour)) != nil)
        #expect(CaskCatalogStore.request(url: url, state: state, hasCopy: false, now: Self.t0.addingTimeInterval(Self.hour)) != nil,
                "with no copy, it's fetched whatever the record says")
        let fresh = CaskCatalogStore.request(url: url, state: state, hasCopy: false, now: Self.t0)
        #expect(fresh?.value(forHTTPHeaderField: "If-None-Match") == nil)
    }
}
