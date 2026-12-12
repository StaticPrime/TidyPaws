import Foundation
import Testing
@testable import TidyPawsKit

/// Asking Apple's public lookup about the App Store's apps, without going online.
struct AppStoreLookupTests {
    /// Apple's answer, as it gives it: a Mac app, an app sold for iPhone too (answered as the iPhone app), and one
    /// without a version.
    static let answer = Data("""
    {"resultCount": 3, "results": [
      {"wrapperType": "software", "kind": "mac-software", "bundleId": "com.example.Notes", "trackId": 1234567890,
       "trackName": "Notes Pro", "version": "3.2", "minimumOsVersion": "14.0",
       "releaseNotes": "Folders can be shared.\\nSyncing no longer stalls."},
      {"wrapperType": "software", "kind": "software", "bundleId": "com.example.Flight", "trackId": 899247664,
       "version": "4.4.1", "minimumOsVersion": "16.0"},
      {"wrapperType": "software", "kind": "mac-software", "bundleId": "com.example.Broken", "trackId": 42}
    ]}
    """.utf8)

    static func storeApp(_ name: String, id: String, version: String) -> UpdatableApp {
        UpdatableApp(path: "/Applications/\(name).app", bundleID: id, shortVersion: version, isFromAppStore: true)
    }

    @Test("Apple is asked by bundle ID and country only, a hundred apps to a request, never from a cache")
    func requests() throws {
        let ids = (0 ..< 150).map { "com.example.app\($0)" } + ["com.example.app0"]
        let requests = AppStoreLookup.requests(for: ids, country: "gb")
        #expect(requests.count == 2)
        let first = try #require(requests.first?.url)
        let components = try #require(URLComponents(url: first, resolvingAgainstBaseURL: false))
        #expect(components.scheme == "https" && components.host == "itunes.apple.com" && components.path == "/lookup")
        #expect(components.queryItems?.map(\.name) == ["bundleId", "country"])
        #expect(components.queryItems?.last?.value == "gb")
        let asked = requests.flatMap { request in
            URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first?.value?
                .split(separator: ",").map(String.init) ?? []
        }
        #expect(asked.count == 150 && Set(asked).count == 150, "each app once")
        #expect(requests.allSatisfy { $0.httpMethod == "GET" && $0.cachePolicy == .reloadIgnoringLocalCacheData })
        #expect(AppStoreLookup.requests(for: [], country: "us").isEmpty)
    }

    @Test("the store asked is the Mac's region, or the United States' when the region isn't a country")
    func country() {
        #expect(AppStoreLookup.country(Locale(identifier: "en_GB")) == "gb")
        #expect(AppStoreLookup.country(Locale(identifier: "fr_CA")) == "ca")
        #expect(AppStoreLookup.country(Locale(identifier: "es_419")) == "us")
    }

    @Test("Apple's answer is read app by app, saying which are Mac apps")
    func parse() throws {
        let releases = try AppStoreLookup.parse(Self.answer)
        #expect(releases.map(\.bundleID) == ["com.example.Notes", "com.example.Flight"])
        #expect(releases.first == AppStoreLookup.Release(bundleID: "com.example.Notes", storeID: 1_234_567_890, version: "3.2",
                                                         minimumSystemVersion: "14.0",
                                                         releaseNotes: "Folders can be shared.\nSyncing no longer stalls.",
                                                         isMac: true))
        #expect(releases.last?.isMac == false)
        #expect(throws: (any Error).self) { try AppStoreLookup.parse(Data("<html>".utf8)) }
    }

    @Test("a newer Mac version that runs here is an update, opened at the app's page in the App Store")
    func candidate() throws {
        let release = AppStoreLookup.Release(bundleID: "com.example.Notes", storeID: 1_234_567_890, version: "3.2",
                                             minimumSystemVersion: "14.0", releaseNotes: "Shared folders.")
        let app = Self.storeApp("Notes Pro", id: "com.example.Notes", version: "3.1")
        let update = try #require(UpdateFinder.candidate(for: app, release: release, system: "15.0"))
        #expect(update.source == .appStore && update.availableVersion == "3.2" && update.installedVersion == "3.1")
        #expect(update.releaseNotes == .text("Shared folders.", format: .plain))
        #expect(update.appStorePage.absoluteString == "macappstore://apps.apple.com/app/id1234567890")
        #expect(InstallPlan.problem(for: update) == nil && !InstallPlan.needsDownload(update))

        #expect(UpdateFinder.candidate(for: Self.storeApp("Notes Pro", id: "com.example.Notes", version: "3.2"),
                                       release: release, system: "15.0") == nil, "already up to date")
        #expect(UpdateFinder.candidate(for: Self.storeApp("Notes Pro", id: "com.example.Notes", version: "3.10"),
                                       release: release, system: "15.0") == nil, "newer than the store's")
        #expect(UpdateFinder.candidate(for: app, release: release, system: "13.6") == nil, "needs a newer macOS")
        var iPhone = release
        iPhone.isMac = false
        #expect(UpdateFinder.candidate(for: app, release: iPhone, system: "15.0") == nil, "the iPhone app's version")
    }

    @Test("A check asks Apple once about the App Store's apps, lists their updates, and says which Apple didn't cover")
    func check() async throws {
        let fixture = try Fixture()
        let apple = PretendServer()
        apple.answer(PretendServer.Answer(status: 200, body: Self.answer))
        let feeds = PretendServer()
        let checker = UpdateChecker(catalogStore: CaskCatalogStore(folder: fixture.path("Caches"), fetcher: PretendServer()),
                                    appcasts: AppcastFetcher(fetcher: feeds),
                                    appStore: AppStoreLookup(fetcher: apple, country: "us"), system: "15.0.0",
                                    isAppleSilicon: true, caskPrefixes: [])
        let apps = [Self.storeApp("Notes Pro", id: "com.example.Notes", version: "3.1"),
                    Self.storeApp("TestFlight", id: "com.example.Flight", version: "4.4.0"),
                    Self.storeApp("Gone", id: "com.example.Gone", version: "1.0")]
        let found = await checker.check(apps)
        #expect(found.candidates.map(\.appName) == ["Notes Pro"])
        #expect(found.candidates.first?.appStoreID == 1_234_567_890)
        #expect(found.appStore == AppStoreAnswer(unanswered: ["/Applications/Gone.app", "/Applications/TestFlight.app"]))
        #expect(found.installable.isEmpty, "the App Store installs them, not TidyPaws")
        // One request, naming only the App Store's apps.
        let asked = try #require(apple.requests.first?.url)
        #expect(apple.requests.count == 1)
        #expect(URLComponents(url: asked, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
            == "com.example.Flight,com.example.Gone,com.example.Notes")
        #expect(feeds.requests.isEmpty)
    }

    @Test("With the lookup off Apple isn't asked; when Apple can't be reached, the check says so")
    func offOrUnreachable() async throws {
        let fixture = try Fixture()
        let apps = [Self.storeApp("Notes Pro", id: "com.example.Notes", version: "3.1")]
        let off = UpdateChecker(catalogStore: CaskCatalogStore(folder: fixture.path("Caches"), fetcher: PretendServer()),
                                system: "15.0.0", isAppleSilicon: true, caskPrefixes: [])
        let unasked = await off.check(apps)
        #expect(unasked.appStore == nil && unasked.candidates.isEmpty)
        #expect(unasked.appStoreApps == ["/Applications/Notes Pro.app"])

        let apple = PretendServer()
        apple.answer(PretendServer.Answer(status: 503))
        let down = UpdateChecker(catalogStore: CaskCatalogStore(folder: fixture.path("Caches"), fetcher: PretendServer()),
                                 appStore: AppStoreLookup(fetcher: apple, country: "us"), system: "15.0.0",
                                 isAppleSilicon: true, caskPrefixes: [])
        let failed = await down.check(apps)
        #expect(failed.candidates.isEmpty)
        #expect(failed.appStore?.problem?.contains("The server answered 503") == true)
        #expect(failed.appStore?.unanswered.isEmpty == true)
    }

    @Test("settings saved before the lookup existed have it on; it can be turned off and stays off")
    func setting() throws {
        let old = try JSONDecoder().decode(TidySettings.self, from: Data(#"{"watchesApps": true}"#.utf8))
        #expect(old.asksAppStore)
        var settings = TidySettings()
        settings.asksAppStore = false
        let again = try JSONDecoder().decode(TidySettings.self, from: JSONEncoder().encode(settings))
        #expect(!again.asksAppStore)
    }
}
