import Foundation

/// Apple's public lookup of the App Store (the iTunes Search API's `lookup`), which says which version the App Store
/// has of each app. It's asked once a check, about every App Store app on the Mac together, by bundle ID: without an
/// Apple ID, and with nothing else about the Mac but the country, which picks the store.
///
/// Only Apple's answers for Mac apps are used. For an app sold for iPhone and iPad as well, Apple answers with the
/// iPhone version, which says nothing about the Mac's: the App Store's own Updates page is left to show that one.
public struct AppStoreLookup: Sendable {
    /// What the App Store has of one app.
    public struct Release: Codable, Sendable, Equatable {
        public var bundleID: String
        /// The App Store's number for the app, which its page is found by.
        public var storeID: Int
        public var version: String
        public var minimumSystemVersion: String?
        public var releaseNotes: String?
        /// Whether Apple answered for a Mac app, rather than an iPhone and iPad one.
        public var isMac: Bool

        public init(bundleID: String, storeID: Int, version: String, minimumSystemVersion: String? = nil,
                    releaseNotes: String? = nil, isMac: Bool = true) {
            self.bundleID = bundleID
            self.storeID = storeID
            self.version = version
            self.minimumSystemVersion = minimumSystemVersion
            self.releaseNotes = releaseNotes
            self.isMac = isMac
        }
    }

    public static let address = URL(string: "https://itunes.apple.com/lookup")!
    /// How many apps one request asks about.
    public static let batchSize = 100
    /// More than this isn't an answer about a few hundred apps.
    public static let sizeLimit = 16 << 20

    public var fetcher: any UpdateFetching
    /// The store asked, by its two-letter country code.
    public var country: String

    public init(fetcher: any UpdateFetching = SessionFetcher(), country: String = AppStoreLookup.country()) {
        self.fetcher = fetcher
        self.country = country
    }

    /// The Mac's region, as a store's country code: the United States' when the region isn't a country.
    public static func country(_ locale: Locale = .current) -> String {
        let code = locale.region?.identifier ?? ""
        return code.count == 2 && code.allSatisfy(\.isASCII) && code.allSatisfy(\.isLetter) ? code.lowercased() : "us"
    }

    /// The requests that ask about these apps, a batch at a time: plain GETs, never served from a cache.
    public static func requests(for bundleIDs: [String], country: String) -> [URLRequest] {
        let ids = Array(Set(bundleIDs.filter { !$0.isEmpty })).sorted()
        return stride(from: 0, to: ids.count, by: batchSize).compactMap { start in
            var components = URLComponents(url: address, resolvingAgainstBaseURL: false)
            components?.queryItems = [URLQueryItem(name: "bundleId",
                                                   value: ids[start ..< min(start + batchSize, ids.count)].joined(separator: ",")),
                                      URLQueryItem(name: "country", value: country)]
            guard let url = components?.url else { return nil }
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            request.httpMethod = "GET"
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            return request
        }
    }

    /// Each app in Apple's answer. One without a bundle ID, store number or version is passed over.
    public static func parse(_ data: Data) throws -> [Release] {
        guard data.count <= sizeLimit else { throw FetchProblem.tooLarge }
        struct Answer: Decodable { var results: [Result] }
        struct Result: Decodable {
            var kind: String?
            var bundleId: String?
            var trackId: Int?
            var version: String?
            var minimumOsVersion: String?
            var releaseNotes: String?
        }
        return try JSONDecoder().decode(Answer.self, from: data).results.compactMap { result in
            guard let id = result.bundleId, !id.isEmpty, let store = result.trackId,
                  let version = result.version?.trimmingCharacters(in: .whitespaces), !version.isEmpty else { return nil }
            return Release(bundleID: id, storeID: store, version: version, minimumSystemVersion: result.minimumOsVersion,
                           releaseNotes: result.releaseNotes, isMac: result.kind == "mac-software")
        }
    }

    /// What the App Store has of each of these apps as a Mac app, by bundle ID in lower case. An app Apple didn't
    /// answer about, or answered about only as an iPhone app, is missing.
    public func releases(for bundleIDs: [String]) async throws -> [String: Release] {
        var found: [String: Release] = [:]
        for request in Self.requests(for: bundleIDs, country: country) {
            let (data, response) = try await fetcher.fetch(request)
            guard response.statusCode == 200 else { throw FetchProblem.status(response.statusCode) }
            for release in try Self.parse(data) where release.isMac {
                found[release.bundleID.lowercased()] = release
            }
        }
        return found
    }
}

/// What Apple said about the App Store's apps, when it was asked.
public struct AppStoreAnswer: Codable, Sendable, Equatable {
    /// Why Apple couldn't be asked, when it couldn't.
    public var problem: String?
    /// The App Store apps Apple's answer said nothing about as Mac apps, by path: those sold for iPhone and iPad too, or
    /// not in this country's store. The App Store's Updates page shows theirs.
    public var unanswered: [String]

    public init(problem: String? = nil, unanswered: [String] = []) {
        self.problem = problem
        self.unanswered = unanswered
    }
}

extension UpdateFinder {
    /// What the App Store offers `app`, from Apple's answer: nil unless Apple answered for the Mac app, its version is
    /// newer than the app's `CFBundleShortVersionString`, and it runs on this Mac. The App Store installs it.
    public static func candidate(for app: UpdatableApp, release: AppStoreLookup.Release,
                                 system: String = UpdateFinder.systemVersion) -> UpdateCandidate? {
        guard release.isMac, let installed = app.shortVersion ?? app.bundleVersion,
              VersionOrder.isNewer(release.version, than: installed) else { return nil }
        if let minimum = release.minimumSystemVersion, VersionOrder.compare(system, minimum) == .orderedAscending {
            return nil
        }
        let notes = release.releaseNotes?.trimmingCharacters(in: .whitespacesAndNewlines)
        return UpdateCandidate(appPath: app.path, bundleID: app.bundleID, installedVersion: app.displayVersion,
                               availableVersion: release.version, source: .appStore,
                               releaseNotes: notes.flatMap { $0.isEmpty ? nil : .text($0, format: .plain) },
                               appStoreID: release.storeID)
    }
}
