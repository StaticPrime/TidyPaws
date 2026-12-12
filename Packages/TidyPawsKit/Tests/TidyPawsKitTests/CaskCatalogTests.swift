import Foundation
import Testing
@testable import TidyPawsKit

/// A few casks written the way Homebrew's `cask.json` writes them, trimmed to what matters: an app that updates itself,
/// two casks that install an app of the same name, an app installed under another name, a version with a build after
/// a comma and no checksum, downloads for other Macs, a disabled cask, one with no version, and two entries that
/// aren't casks at all.
enum CaskFixture {
    static let json = Data(#"""
    [
      {"token": "visual-studio-code", "name": ["Microsoft Visual Studio Code", "VS Code"],
       "desc": "Open-source code editor", "homepage": "https://code.visualstudio.com/",
       "url": "https://update.code.visualstudio.com/1.150.0/darwin-arm64/stable", "version": "1.150.0",
       "sha256": "31a90ddefe68a95eb6164aa6e34e9fcbf565ca0fd500f9135fc85629ff1a8a33", "auto_updates": true,
       "artifacts": [
         {"uninstall": [{"launchctl": "com.microsoft.VSCode.ShipIt", "quit": "com.microsoft.VSCode"}]},
         {"app": ["Visual Studio Code.app"], "target": "/Applications/Visual Studio Code.app"},
         {"binary": ["$APPDIR/Visual Studio Code.app/Contents/Resources/app/bin/code"], "target": "$HOMEBREW_PREFIX/bin/code"},
         {"zap": [{"trash": ["~/Library/Application Support/Code"]}]}
       ],
       "depends_on": {"macos": {}}, "variations": {}, "disabled": false},
      {"token": "1password", "name": ["1Password"], "desc": "Password manager",
       "url": "https://downloads.1password.com/mac/1Password-8.12.48-aarch64.zip", "version": "8.12.48",
       "sha256": "c7c5f569a04873d32b741d82d010164eef5e38d0c92e20b538ddc32c96dc4ad2", "auto_updates": true,
       "artifacts": [{"uninstall": [{"quit": "com.1password.1password"}]},
                     {"app": ["1Password.app"], "target": "/Applications/1Password.app"}],
       "depends_on": {"macos": {">=": ["12"]}}, "variations": {}, "disabled": false},
      {"token": "1password@beta", "name": ["1Password"], "desc": "Password manager (beta)",
       "url": "https://downloads.1password.com/mac/1Password-8.13.0-1.BETA-aarch64.zip", "version": "8.13.0-1.BETA",
       "sha256": "no_check", "auto_updates": true,
       "artifacts": [{"uninstall": [{"quit": ["com.1password.1password", "com.1password.browser-helper"]}]},
                     {"app": ["1Password.app"], "target": "/Applications/1Password.app"}],
       "depends_on": {"macos": {">=": ["12"]}}, "variations": {}, "disabled": false},
      {"token": "bitcoin-core", "name": ["Bitcoin Core"], "desc": "Bitcoin client and wallet",
       "url": "https://bitcoincore.org/bin/bitcoin-core-32.1/bitcoin-32.1-arm64-apple-darwin.zip", "version": "32.1",
       "sha256": "8D0C1B0F4E9B7A2C3D4E5F60718293A4B5C6D7E8F9011223344556677889900A",
       "artifacts": [{"app": ["Bitcoin-Qt.app", {"target": "Bitcoin Core.app"}]}],
       "depends_on": {"macos": {">=": ["14"]}}, "variations": {}, "auto_updates": null, "disabled": false},
      {"token": "pretend-viewer", "name": ["Pretend Viewer"], "desc": "Views pretend files",
       "url": "https://example.com/PretendViewer-2.4.1.dmg", "version": "2.4.1,812", "sha256": "no_check",
       "artifacts": [{"app": ["Pretend Viewer.app"], "target": "/Applications/Pretend Viewer.app"},
                     {"uninstall": [{"quit": "com.example.PretendViewer"}]}],
       "depends_on": null, "auto_updates": null, "disabled": false,
       "variations": {
         "arm64_sonoma": {"url": "https://example.com/PretendViewer-2.3.9-sonoma.dmg", "version": "2.3.9,790",
                          "sha256": "1111111111111111111111111111111111111111111111111111111111111111"},
         "sonoma": {"url": "https://example.com/PretendViewer-2.4.1-intel.dmg",
                    "sha256": "2222222222222222222222222222222222222222222222222222222222222222"},
         "x86_64_linux": {"url": "https://example.com/PretendViewer-linux.tar.gz"}
       }},
      {"token": "gone-app", "name": ["Gone"], "url": "https://example.com/Gone.dmg", "version": "1.0",
       "sha256": "no_check", "artifacts": [{"app": ["Gone.app"]}], "disabled": true},
      {"token": "nightly-thing", "name": ["Nightly Thing"], "url": "https://example.com/nightly.dmg",
       "version": "latest", "sha256": "no_check", "artifacts": [{"app": ["Nightly Thing.app"]}]},
      {"token": "odd-one", "version": 5, "artifacts": "not a list", "name": "not a list either"},
      {"not_a_cask": true},
      "not even an object"
    ]
    """#.utf8)

    static func catalog() throws -> CaskCatalog { try CaskCatalog.parse(json) }
}

struct CaskCatalogTests {
    @Test("casks are read with what the Updater keeps, and entries that aren't casks are left out, not fatal")
    func parse() throws {
        let catalog = try CaskFixture.catalog()
        #expect(catalog.casks.map(\.token) == ["visual-studio-code", "1password", "1password@beta", "bitcoin-core",
                                               "pretend-viewer", "gone-app", "nightly-thing"])
        let code = try #require(catalog.casks.first)
        #expect(code.name == "Microsoft Visual Studio Code")
        #expect(code.desc == "Open-source code editor")
        #expect(code.version == "1.150.0")
        #expect(code.autoUpdates)
        #expect(code.sha256 == "31a90ddefe68a95eb6164aa6e34e9fcbf565ca0fd500f9135fc85629ff1a8a33")
        #expect(code.url == URL(string: "https://update.code.visualstudio.com/1.150.0/darwin-arm64/stable"))
        #expect(code.apps == ["Visual Studio Code.app"], "a binary's target isn't an app")
        #expect(code.quits == ["com.microsoft.VSCode"])
        #expect(catalog.casks[3].sha256 == "8d0c1b0f4e9b7a2c3d4e5f60718293a4b5c6d7e8f9011223344556677889900a")
        #expect(catalog.casks[3].minimumSystemVersion == "14")
        #expect(catalog.casks[4].sha256 == nil, "no_check is no checksum")
        #expect(catalog.casks[4].variations.keys.sorted() == ["arm64_sonoma", "sonoma"], "Linux downloads are dropped")
    }

    @Test("casks are found by the app's file name, under the name they install it as, whatever its case")
    func index() throws {
        let catalog = try CaskFixture.catalog()
        #expect(catalog.casks(forApp: "Visual Studio Code.app").map(\.token) == ["visual-studio-code"])
        #expect(catalog.casks(forApp: "bitcoin core.APP").map(\.token) == ["bitcoin-core"])
        #expect(catalog.casks(forApp: "Bitcoin-Qt.app").isEmpty, "it's installed as Bitcoin Core.app")
        #expect(catalog.casks(forApp: "Gone.app").isEmpty, "a disabled cask installs nothing")
        #expect(catalog.casks(forApp: "1Password.app").map(\.token) == ["1password", "1password@beta"])
    }

    @Test("of casks with the same app, the one Homebrew installed wins, then one that quits the app, then the plain one")
    func match() throws {
        let catalog = try CaskFixture.catalog()
        #expect(catalog.match(appFileName: "1Password.app")?.token == "1password")
        #expect(catalog.match(appFileName: "1Password.app", installedTokens: ["1password@beta"])?.token == "1password@beta")
        #expect(catalog.match(appFileName: "1Password.app", bundleID: "com.1password.browser-helper")?.token
            == "1password@beta")
        #expect(catalog.match(appFileName: "Nowhere.app") == nil)
    }

    @Test("a cask's version is compared up to its comma; one that's always the latest has no version")
    func versions() throws {
        #expect(CatalogCask.comparableVersion("2.4.1,812") == "2.4.1")
        #expect(CatalogCask.comparableVersion("1.150.0") == "1.150.0")
        #expect(CatalogCask.comparableVersion(",5") == "")
        let catalog = try CaskFixture.catalog()
        #expect(catalog.match(appFileName: "Nightly Thing.app")?.hasVersion == false)
        #expect(catalog.match(appFileName: "Pretend Viewer.app")?.hasVersion == true)
    }

    @Test("the download for this Mac: Apple silicon's own for this macOS when there is one, Intel's only when named")
    func downloads() throws {
        let viewer = try #require(CaskFixture.catalog().match(appFileName: "Pretend Viewer.app"))
        let sequoia = try #require(viewer.download(system: "15.2", isAppleSilicon: true))
        #expect(sequoia.url == URL(string: "https://example.com/PretendViewer-2.4.1.dmg") && sequoia.sha256 == nil)
        let sonoma = try #require(viewer.download(system: "14.7.1", isAppleSilicon: true))
        #expect(sonoma.url == URL(string: "https://example.com/PretendViewer-2.3.9-sonoma.dmg"))
        #expect(sonoma.version == "2.3.9,790" && sonoma.sha256?.hasPrefix("1111") == true)
        let intel = try #require(viewer.download(system: "14.7.1", isAppleSilicon: false))
        #expect(intel.url == URL(string: "https://example.com/PretendViewer-2.4.1-intel.dmg"))
        #expect(intel.version == "2.4.1,812", "a variation without its own version has the cask's")
        #expect(viewer.download(system: "15.2", isAppleSilicon: false) == nil, "no Intel download for macOS 15")
        #expect(CatalogCask.codename(system: "27.2") == "golden_gate")
    }

    @Test("Homebrew installed a cask when its Caskroom has a folder for it, under any of its prefixes")
    func caskroom() throws {
        let fixture = try Fixture()
        let arm = fixture.root + "/opt/homebrew"
        let intel = fixture.root + "/usr/local"
        try fixture.folder(intel + "/Caskroom/bitcoin-core/32.0")
        try fixture.file(arm + "/Caskroom/not-a-folder", bytes: 1)
        #expect(CaskCatalog.isHomebrewInstalled(token: "bitcoin-core", prefixes: [arm, intel]))
        #expect(!CaskCatalog.isHomebrewInstalled(token: "bitcoin-core", prefixes: [arm]))
        #expect(!CaskCatalog.isHomebrewInstalled(token: "not-a-folder", prefixes: [arm, intel]))
        #expect(!CaskCatalog.isHomebrewInstalled(token: "../Caskroom", prefixes: [arm, intel]))
        #expect(!CaskCatalog.isHomebrewInstalled(token: "", prefixes: [arm, intel]))
        #expect(CaskCatalog.brew(forToken: "bitcoin-core", prefixes: [arm, intel]) == intel + "/bin/brew")
    }

    @Test("what isn't a list of casks is an error")
    func unreadable() {
        #expect(throws: CaskCatalog.Problem.unreadable) { try CaskCatalog.parse(Data("{\"casks\": []}".utf8)) }
        #expect(throws: CaskCatalog.Problem.unreadable) { try CaskCatalog.parse(Data("<html>".utf8)) }
    }
}
