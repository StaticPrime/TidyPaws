import Foundation
import Testing
@testable import TidyPawsKit

extension Fixture {
    /// A pretend app bundle at `path` with `info` as its Info.plist, from the App Store when `appStore` is set.
    @discardableResult
    func app(_ path: String, info: [String: Any], appStore: Bool = false) throws -> String {
        let full = self.path(path)
        try folder(full + "/Contents/MacOS")
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: URL(fileURLWithPath: full + "/Contents/Info.plist"))
        if appStore { try file(full + "/Contents/_MASReceipt/receipt", bytes: 64) }
        return full
    }
}

/// Deciding what the Updater offers each app, from its Sparkle feed or Homebrew's casks.
struct UpdateCandidateTests {
    static let key = Data(repeating: 9, count: 32).base64EncodedString()
    static let feedURL = URL(string: "https://example.com/appcast.xml")!

    static func sparkleApp(build: String = "1900", short: String = "1.9", key: String? = UpdateCandidateTests.key)
        -> UpdatableApp {
        UpdatableApp(path: "/Applications/Pretend App.app", bundleID: "com.example.PretendApp", shortVersion: short,
                     bundleVersion: build, feed: SparkleFeed(url: feedURL, publicEDKey: key))
    }

    static func caskApp(_ fileName: String, version: String, id: String = "com.example.app") -> UpdatableApp {
        UpdatableApp(path: "/Applications/" + fileName, bundleID: id, shortVersion: version, bundleVersion: "1")
    }

    @Test("an app's bundle is read for its identity, versions, Sparkle feed and whether the App Store sold it")
    func read() throws {
        let fixture = try Fixture()
        let path = try fixture.app("Applications/Pretend App.app", info: [
            "CFBundleIdentifier": "com.example.PretendApp", "CFBundleShortVersionString": "1.9 ",
            "CFBundleVersion": "1900", "SUFeedURL": Self.feedURL.absoluteString, "SUPublicEDKey": Self.key,
        ])
        let app = try #require(UpdatableApp.read(path))
        #expect(app.bundleID == "com.example.PretendApp")
        #expect(app.fileName == "Pretend App.app")
        #expect(app.shortVersion == "1.9" && app.bundleVersion == "1900")
        #expect(app.feed == SparkleFeed(url: Self.feedURL, publicEDKey: Self.key))
        #expect(!app.isFromAppStore)
        let store = try fixture.app("Applications/Store.app", info: ["CFBundleIdentifier": "com.example.Store"],
                                    appStore: true)
        #expect(UpdatableApp.read(store)?.isFromAppStore == true)
        let nameless = try fixture.app("Applications/Nameless.app", info: ["CFBundleName": "Nameless"])
        #expect(UpdatableApp.read(nameless) == nil)
    }

    @Test("an App Store app is left to the App Store, with no version asked of Apple")
    func appStore() throws {
        let app = UpdatableApp(path: "/Applications/Store.app", bundleID: "com.example.Store", shortVersion: "3.0",
                               isFromAppStore: true)
        let candidate = try #require(UpdateFinder.candidate(for: app, appcast: nil, catalog: CaskFixture.catalog()))
        #expect(candidate.source == .appStore)
        #expect(candidate.availableVersion == nil && candidate.downloadURL == nil)
        #expect(InstallPlan.problem(for: candidate) == nil)
    }

    @Test("a Sparkle app is offered its feed's newest release, checked with its own EdDSA key")
    func sparkle() throws {
        let appcast = try Appcast.parse(AppcastTests.feed)
        let candidate = try #require(UpdateFinder.candidate(for: Self.sparkleApp(), appcast: appcast, catalog: nil,
                                                            system: "15.1", isAppleSilicon: true))
        #expect(candidate.source == .sparkle(feed: Self.feedURL))
        #expect(candidate.installedVersion == "1.9" && candidate.availableVersion == "2.0")
        #expect(candidate.downloadURL == URL(string: "https://example.com/PretendApp-2.0.dmg"))
        #expect(candidate.expectedSize == 2000)
        #expect(candidate.check == .edDSA(signature: "two==", publicKey: Self.key))
        #expect(candidate.releaseNotes == .link(URL(string: "https://example.com/notes/2.0.html")!))
        #expect(!candidate.isHomebrewInstalled && !candidate.installsPackage)
        #expect(InstallPlan.problem(for: candidate) == nil)
    }

    @Test("a Sparkle app is compared by its build, and one that's up to date is offered nothing")
    func sparkleUpToDate() throws {
        let appcast = try Appcast.parse(AppcastTests.feed)
        #expect(UpdateFinder.candidate(for: Self.sparkleApp(build: "2000", short: "2.0"), appcast: appcast,
                                       catalog: nil, system: "15.1", isAppleSilicon: true) == nil)
        // The short version would say otherwise; the build is what Sparkle compares.
        #expect(UpdateFinder.candidate(for: Self.sparkleApp(build: "2000", short: "1.0"), appcast: appcast,
                                       catalog: nil, system: "15.1", isAppleSilicon: true) == nil)
    }

    @Test("a Sparkle app is checked against its feed only: without the feed, a cask for it isn't used")
    func feedOnly() throws {
        let app = UpdatableApp(path: "/Applications/Bitcoin Core.app", bundleID: "org.bitcoinfoundation.Bitcoin-Qt",
                               shortVersion: "30.0", bundleVersion: "30.0",
                               feed: SparkleFeed(url: Self.feedURL, publicEDKey: Self.key))
        #expect(UpdateFinder.candidate(for: app, appcast: nil, catalog: try CaskFixture.catalog(), system: "15.1",
                                       isAppleSilicon: true) == nil)
    }

    @Test("an app with only a DSA key, or a release without an EdDSA signature, is left to the app")
    func dsaOnly() throws {
        let appcast = try Appcast.parse(AppcastTests.feed)
        let noKey = try #require(UpdateFinder.candidate(for: Self.sparkleApp(key: nil), appcast: appcast, catalog: nil,
                                                        system: "15.1", isAppleSilicon: true))
        #expect(noKey.check == DownloadCheck.unverifiable)
        #expect(InstallPlan.problem(for: noKey) == .notCheckable)
        let unsigned = try #require(UpdateFinder.candidate(for: Self.sparkleApp(build: "1800"), appcast: appcast,
                                                           catalog: nil, system: "15.1", isAppleSilicon: false))
        #expect(unsigned.availableVersion == "1.9" && unsigned.check == DownloadCheck.unverifiable)
    }

    @Test("a release whose download holds an installer package inside an archive is installed through Installer")
    func packaged() throws {
        let item = AppcastItem(version: "2000", downloadURL: URL(string: "https://example.com/a.zip"),
                               edSignature: "sig==", installationType: "package")
        let candidate = try #require(UpdateFinder.candidate(for: Self.sparkleApp(), item: item,
                                                            feed: Self.sparkleApp().feed!))
        #expect(candidate.installsPackage)
        #expect(InstallPlan.problem(for: candidate) == nil)
        #expect(InstallPlan.opensInstaller(candidate, kind: .zip))
    }

    @Test("other apps are matched to a cask by file name and compared by their short version, with its checksum")
    func cask() throws {
        let catalog = try CaskFixture.catalog()
        let app = Self.caskApp("Bitcoin Core.app", version: "31.0")
        let candidate = try #require(UpdateFinder.candidate(for: app, appcast: nil, catalog: catalog, system: "15.1",
                                                            isAppleSilicon: true, caskPrefixes: []))
        #expect(candidate.source == .cask(token: "bitcoin-core"))
        #expect(candidate.installedVersion == "31.0" && candidate.availableVersion == "32.1")
        #expect(candidate.check == .sha256("8d0c1b0f4e9b7a2c3d4e5f60718293a4b5c6d7e8f9011223344556677889900a"))
        #expect(candidate.downloadURL?.lastPathComponent == "bitcoin-32.1-arm64-apple-darwin.zip")
        #expect(candidate.summary == "Bitcoin client and wallet")
        #expect(!candidate.isHomebrewInstalled)
        #expect(InstallPlan.problem(for: candidate) == nil)
        #expect(UpdateFinder.candidate(for: app, appcast: nil, catalog: catalog, system: "13.7", isAppleSilicon: true,
                                       caskPrefixes: []) == nil, "it needs macOS 14")
        #expect(UpdateFinder.candidate(for: Self.caskApp("Bitcoin Core.app", version: "32.1"), appcast: nil,
                                       catalog: catalog, system: "15.1", isAppleSilicon: true, caskPrefixes: []) == nil)
    }

    @Test("a cask's version is compared up to its comma, and one without a checksum relies on the code signature")
    func caskWithBuild() throws {
        let catalog = try CaskFixture.catalog()
        let candidate = try #require(UpdateFinder.candidate(
            for: Self.caskApp("Pretend Viewer.app", version: "2.4"), appcast: nil, catalog: catalog, system: "15.1",
            isAppleSilicon: true, caskPrefixes: []))
        #expect(candidate.availableVersion == "2.4.1")
        #expect(candidate.check == .codeSignatureOnly)
        #expect(UpdateFinder.candidate(for: Self.caskApp("Pretend Viewer.app", version: "2.4.1"), appcast: nil,
                                       catalog: catalog, system: "15.1", isAppleSilicon: true, caskPrefixes: []) == nil)
        // On macOS 14, Homebrew's download for it is an older build.
        #expect(UpdateFinder.candidate(for: Self.caskApp("Pretend Viewer.app", version: "2.4"), appcast: nil,
                                       catalog: catalog, system: "14.6", isAppleSilicon: true, caskPrefixes: []) == nil)
    }

    @Test("a cask that updates itself is offered as such, with nothing for TidyPaws to download")
    func updatesItself() throws {
        let candidate = try #require(UpdateFinder.candidate(
            for: Self.caskApp("Visual Studio Code.app", version: "1.149.2", id: "com.microsoft.VSCode"), appcast: nil,
            catalog: CaskFixture.catalog(), system: "15.1", isAppleSilicon: true, caskPrefixes: []))
        #expect(candidate.source == .updatesItself)
        #expect(candidate.availableVersion == "1.150.0")
        #expect(candidate.downloadURL == nil)
        #expect(InstallPlan.problem(for: candidate) == nil)
    }

    @Test("a cask that's always the latest, or an app no cask installs, is offered nothing")
    func nothing() throws {
        let catalog = try CaskFixture.catalog()
        for name in ["Nightly Thing.app", "Gone.app", "Nowhere.app"] {
            #expect(UpdateFinder.candidate(for: Self.caskApp(name, version: "0.1"), appcast: nil, catalog: catalog,
                                           system: "15.1", isAppleSilicon: true, caskPrefixes: []) == nil, "\(name)")
        }
    }

    @Test("a copy Homebrew installed is noted, and its own cask is the one compared")
    func homebrew() throws {
        let fixture = try Fixture()
        let prefix = fixture.root + "/opt/homebrew"
        try fixture.folder(prefix + "/Caskroom/1password@beta/8.12.0")
        try fixture.folder(prefix + "/Caskroom/bitcoin-core/31.0")
        let catalog = try CaskFixture.catalog()
        let beta = try #require(UpdateFinder.candidate(
            for: Self.caskApp("1Password.app", version: "8.12.0", id: "com.1password.1password"), appcast: nil,
            catalog: catalog, system: "15.1", isAppleSilicon: true, caskPrefixes: [prefix]))
        #expect(beta.availableVersion == "8.13.0-1.BETA" && beta.isHomebrewInstalled)
        let bitcoin = try #require(UpdateFinder.candidate(
            for: Self.caskApp("Bitcoin Core.app", version: "31.0"), appcast: nil, catalog: catalog, system: "15.1",
            isAppleSilicon: true, caskPrefixes: [prefix]))
        #expect(bitcoin.isHomebrewInstalled)
        #expect(UpdateFinder.homebrewToken(for: Self.caskApp("Bitcoin Core.app", version: "1"), in: catalog,
                                           prefixes: [prefix]) == "bitcoin-core")
    }

    @Test("a candidate survives being sent between TidyPaws' programs")
    func codable() throws {
        let candidates = [
            UpdateCandidate(appPath: "/Applications/A.app", bundleID: "a", installedVersion: "1", availableVersion: "2",
                            source: .sparkle(feed: Self.feedURL), downloadURL: URL(string: "https://example.com/a.zip"),
                            expectedSize: 5, check: .edDSA(signature: "s", publicKey: "k"),
                            releaseNotes: .text("<p>Hi</p>", format: .html)),
            UpdateCandidate(appPath: "/Applications/B.app", bundleID: "b", installedVersion: "1", availableVersion: "2",
                            source: .cask(token: "b"), check: .sha256("00"), summary: "B", isHomebrewInstalled: true),
            UpdateCandidate(appPath: "/Applications/C.app", bundleID: "c", installedVersion: "1", availableVersion: nil,
                            source: .appStore),
            UpdateCandidate(appPath: "/Applications/D.app", bundleID: "d", installedVersion: "1", availableVersion: "3",
                            source: .updatesItself, check: .codeSignatureOnly),
        ]
        let decoded = try JSONDecoder().decode([UpdateCandidate].self, from: JSONEncoder().encode(candidates))
        #expect(decoded == candidates)
        #expect(decoded[0].appName == "A" && decoded[0].id == "/Applications/A.app")
    }
}
