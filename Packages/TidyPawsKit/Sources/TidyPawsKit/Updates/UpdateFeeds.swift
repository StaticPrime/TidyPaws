import Foundation

/// Asks the network for something. TidyPaws uses URLSession; tests answer from what they hold, so nothing in them goes
/// online.
public protocol UpdateFetching: Sendable {
    /// The body and response for `request`, whatever its status.
    func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse)
    /// Downloads `request`'s body to `destination`, which mustn't exist yet, for a file too large to hold in memory.
    func download(_ request: URLRequest, to destination: URL) async throws -> HTTPURLResponse
}

/// Why something couldn't be fetched.
public enum FetchProblem: Error, Equatable, CustomStringConvertible {
    case notHTTP
    case status(Int)
    case tooLarge

    public var description: String {
        switch self {
        case .notHTTP: "The server’s answer couldn’t be read."
        case let .status(code): "The server answered \(code)."
        case .tooLarge: "The server sent more than expected."
        }
    }
}

/// Fetches with a URLSession that keeps nothing: no cookies, no cache and no stored passwords, so one request can't
/// tell a server anything about another.
public struct SessionFetcher: UpdateFetching {
    public let session: URLSession

    public init(session: URLSession = SessionFetcher.makeSession()) {
        self.session = session
    }

    public static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 60
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }

    public func fetch(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw FetchProblem.notHTTP }
        return (data, http)
    }

    public func download(_ request: URLRequest, to destination: URL) async throws -> HTTPURLResponse {
        let (file, response) = try await session.download(for: request)
        guard let http = response as? HTTPURLResponse else {
            try? FileManager.default.removeItem(at: file)
            throw FetchProblem.notHTTP
        }
        try FileManager.default.moveItem(at: file, to: destination)
        return http
    }
}

/// Fetches apps' Sparkle feeds, on demand: each is the same request the app's own updater makes, with nothing about
/// the Mac added.
public struct AppcastFetcher: Sendable {
    public var fetcher: any UpdateFetching

    public init(fetcher: any UpdateFetching = SessionFetcher()) {
        self.fetcher = fetcher
    }

    /// The request for `feed`: a plain GET of its address, never served from a cache.
    public static func request(for feed: SparkleFeed) -> URLRequest {
        var request = URLRequest(url: feed.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        request.httpMethod = "GET"
        request.setValue("application/rss+xml, application/xml;q=0.9, */*;q=0.1", forHTTPHeaderField: "Accept")
        return request
    }

    public func appcast(for feed: SparkleFeed) async throws -> Appcast {
        let (data, response) = try await fetcher.fetch(Self.request(for: feed))
        guard response.statusCode == 200 else { throw FetchProblem.status(response.statusCode) }
        guard data.count <= Appcast.sizeLimit else { throw FetchProblem.tooLarge }
        return try Appcast.parse(data)
    }
}

/// Homebrew's cask catalog, kept on disk with the ETag it came with. It's asked for at most once a day, with a
/// conditional GET, so Homebrew sends it again only when it has changed; between times, and whenever Homebrew can't be
/// reached, the copy kept is used.
public struct CaskCatalogStore: Sendable {
    /// What's remembered about the copy kept.
    public struct State: Codable, Sendable, Equatable {
        /// Homebrew's tag for the copy kept, sent back to ask whether it has changed.
        public var etag: String?
        /// When Homebrew last answered.
        public var checkedAt: Date?

        public init(etag: String? = nil, checkedAt: Date? = nil) {
            self.etag = etag
            self.checkedAt = checkedAt
        }
    }

    public static let day: TimeInterval = 24 * 60 * 60

    /// TidyPaws' folder for the copy and what's remembered about it.
    public var folder: String
    public var fetcher: any UpdateFetching
    public var now: @Sendable () -> Date
    public var interval: TimeInterval
    public var url: URL

    public init(folder: String, fetcher: any UpdateFetching = SessionFetcher(),
                now: @escaping @Sendable () -> Date = { Date() }, interval: TimeInterval = Self.day,
                url: URL = CaskCatalog.url) {
        self.folder = folder
        self.fetcher = fetcher
        self.now = now
        self.interval = interval
        self.url = url
    }

    var copyPath: String { (folder as NSString).appendingPathComponent("cask.json") }
    var statePath: String { (folder as NSString).appendingPathComponent("cask-state.json") }

    /// The request to make at `now`, or nil when the copy kept is less than `interval` old. It asks only for a
    /// changed catalog when there's a copy and a tag to compare with. A clock set back past the last answer makes one
    /// due at once.
    public static func request(url: URL, state: State, hasCopy: Bool, now: Date,
                               interval: TimeInterval = day) -> URLRequest? {
        if hasCopy, let checked = state.checkedAt, now >= checked, now < checked.addingTimeInterval(interval) {
            return nil
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if hasCopy, let etag = state.etag, !etag.isEmpty { request.setValue(etag, forHTTPHeaderField: "If-None-Match") }
        return request
    }

    /// What's remembered about the copy kept; nothing when there's no record.
    public func state() -> State {
        guard let data = FileManager.default.contents(atPath: statePath),
              let state = try? JSONDecoder().decode(State.self, from: data) else { return State() }
        return state
    }

    /// The copy kept, without going online; nil when there's none or it can't be read.
    public func keptCatalog() -> CaskCatalog? {
        FileManager.default.contents(atPath: copyPath).flatMap { try? CaskCatalog.parse($0) }
    }

    /// The catalog: the copy kept when it's fresh or Homebrew says it hasn't changed, otherwise Homebrew's new one,
    /// which is then kept. When Homebrew can't be reached or answers oddly, the copy kept is used, however old; with
    /// no copy, the problem is thrown. A catalog that can't be kept (the disk is full, say) is still used.
    public func catalog() async throws -> CaskCatalog {
        let state = state()
        let kept = FileManager.default.contents(atPath: copyPath)
        let at = now()
        let request = Self.request(url: url, state: state, hasCopy: kept != nil, now: at, interval: interval)
        guard let request else {
            if let kept, let catalog = try? CaskCatalog.parse(kept) { return catalog }
            return try await fetchedAgain(at: at)
        }
        do {
            let (data, response) = try await fetcher.fetch(request)
            switch response.statusCode {
            case 304:
                guard let kept else { throw FetchProblem.status(304) }
                let catalog = try CaskCatalog.parse(kept)
                try? save(State(etag: response.value(forHTTPHeaderField: "ETag") ?? state.etag, checkedAt: at))
                return catalog
            case 200:
                let catalog = try CaskCatalog.parse(data)
                try? keep(data, etag: response.value(forHTTPHeaderField: "ETag"), at: at)
                return catalog
            default:
                throw FetchProblem.status(response.statusCode)
            }
        } catch {
            if let kept, let catalog = try? CaskCatalog.parse(kept) { return catalog }
            throw error
        }
    }

    /// A fresh copy, asked for without a tag, for when the copy kept can't be read.
    private func fetchedAgain(at: Date) async throws -> CaskCatalog {
        guard let request = Self.request(url: url, state: State(), hasCopy: false, now: at, interval: interval) else {
            throw CaskCatalog.Problem.unreadable
        }
        let (data, response) = try await fetcher.fetch(request)
        guard response.statusCode == 200 else { throw FetchProblem.status(response.statusCode) }
        let catalog = try CaskCatalog.parse(data)
        try? keep(data, etag: response.value(forHTTPHeaderField: "ETag"), at: at)
        return catalog
    }

    private func keep(_ data: Data, etag: String?, at: Date) throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try data.write(to: URL(fileURLWithPath: copyPath), options: .atomic)
        try save(State(etag: etag, checkedAt: at))
    }

    private func save(_ state: State) throws {
        try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(state).write(to: URL(fileURLWithPath: statePath), options: .atomic)
    }
}
