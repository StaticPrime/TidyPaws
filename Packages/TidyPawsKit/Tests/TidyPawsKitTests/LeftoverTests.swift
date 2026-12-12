import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Leftovers")
struct LeftoverTests {
    static let month: TimeInterval = 40 * Fixture.day

    /// The pretend Mac with Paws and Other installed, and what a removed app, Gone, left behind a while ago.
    static func gone(_ apps: AppFixture) throws {
        let fixture = apps.fixture
        for path in ["Library/Application Support/org.gone.Thing/db", "Library/Caches/org.gone.Thing/c",
                     "Library/Preferences/org.gone.Thing.plist",
                     "Library/Preferences/ByHost/org.gone.Thing.AE665D48-4A94-548C-8B64-2DBF18FA82A9.plist",
                     "Library/Saved Application State/org.gone.Thing.savedState/windows.plist",
                     "Library/Application Support/GoneData/notes",
                     // Not left over: an installed app's maker, a framework many apps share, macOS's own, and a tool's.
                     "Library/Caches/com.example.Updater/c", "Library/Caches/org.sparkle-project.Sparkle/c",
                     "Library/Caches/com.apple.Gone/c", "Library/Caches/org.swift.swiftpm/c",
                     // Named after a bundle ID, but too short to be sure of.
                     "Library/Caches/gone.Thing/c"] {
            try fixture.file(path, age: month)
        }
        for folder in ["Library/Application Support/org.gone.Thing", "Library/Caches/org.gone.Thing",
                       "Library/Saved Application State/org.gone.Thing.savedState", "Library/Application Support/GoneData",
                       "Library/Caches/com.example.Updater", "Library/Caches/org.sparkle-project.Sparkle",
                       "Library/Caches/com.apple.Gone", "Library/Caches/org.swift.swiftpm", "Library/Caches/gone.Thing"] {
            try fixture.age(fixture.path(folder), month)
        }
        // A helper the removed app installed for everyone, and the daemon that starts it.
        let helper = try fixture.file(apps.system + "/Library/PrivilegedHelperTools/org.gone.Thing.helper", age: month)
        try apps.write(["Label": "org.gone.Thing.helper", "Program": helper],
                       to: apps.system + "/Library/LaunchDaemons/org.gone.Thing.helper.plist")
        try fixture.age(apps.system + "/Library/LaunchDaemons/org.gone.Thing.helper.plist", month)
    }

    static let goneCask = CaskBook.Cask(token: "gone", apps: ["Gone.app"],
                                        paths: ["~/Library/Application Support/GoneData", "~/Library/Application Support/com.example.Paws"])

    static func finder(_ apps: AppFixture, registered: Set<String> = [], quietDays: Int = 30) -> LeftoverFinder {
        LeftoverFinder(environment: apps.fixture.environment, neverTouch: apps.fixture.neverTouch,
                       casks: CaskBook(casks: [apps.pawsCask, apps.otherCask, goneCask]), system: apps.system,
                       isRegistered: { registered.contains($0) }, ruleNames: ["org.swift.swiftpm"], quietDays: quietDays)
    }

    static func installed(_ apps: AppFixture) -> InstalledClaims {
        InstalledClaims(apps: [apps.paws, apps.other], files: apps.files().map(\.path))
    }

    @Test("What a removed app left behind is found by its bundle ID, and by Homebrew's list unticked")
    func finds() throws {
        let apps = try AppFixture()
        try Self.gone(apps)
        let found = Self.finder(apps).scan(installed: Self.installed(apps))
        let items = found.groups.flatMap(\.items)
        let names = Set(items.map { apps.relative($0.path) })
        #expect(names == ["~/Library/Application Support/org.gone.Thing", "~/Library/Caches/org.gone.Thing",
                          "~/Library/Preferences/org.gone.Thing.plist",
                          "~/Library/Preferences/ByHost/org.gone.Thing.AE665D48-4A94-548C-8B64-2DBF18FA82A9.plist",
                          "~/Library/Saved Application State/org.gone.Thing.savedState",
                          "~/Library/Application Support/GoneData",
                          "/Library/PrivilegedHelperTools/org.gone.Thing.helper",
                          "/Library/LaunchDaemons/org.gone.Thing.helper.plist"])
        // Named after Gone's bundle ID: ticked. Only Homebrew's list says GoneData is Gone's: not ticked.
        let data = try #require(items.first { $0.path.hasSuffix("/GoneData") })
        #expect(!data.selected)
        #expect(data.note != nil)
        #expect(items.filter { !$0.path.hasSuffix("/GoneData") }.allSatisfy { $0.selected })
        // Gone's for every account are a group of their own, deleted after a password.
        let everyone = try #require(found.groups.first { $0.needsAdmin })
        #expect(everyone.removal == .delete)
        #expect(everyone.items.count == 2)
        #expect(found.groups.filter { !$0.needsAdmin }.allSatisfy { $0.removal == .trash })
        // An installed app's files that Homebrew's list for Gone also names stay.
        #expect(!names.contains("~/Library/Application Support/com.example.Paws"))
    }

    @Test("What changed lately, or what Launch Services knows an app for, isn't left over")
    func recentAndRegistered() throws {
        let apps = try AppFixture()
        try Self.gone(apps)
        try apps.fixture.file("Library/Caches/org.gone.Thing/new")
        var found = Self.finder(apps).scan(installed: Self.installed(apps))
        #expect(!found.groups.flatMap(\.items).contains { $0.path.hasSuffix("Caches/org.gone.Thing") })

        found = Self.finder(apps, registered: ["org.gone.Thing"]).scan(installed: Self.installed(apps))
        #expect(!found.groups.flatMap(\.items).contains { $0.path.contains("org.gone.Thing") })
    }

    @Test("Bundle IDs become names: by Homebrew's list when it knows them, else from the ID")
    func titles() {
        #expect(LeftoverFinder.title(for: "com.spotify.client") == "Spotify")
        #expect(LeftoverFinder.title(for: "org.videolan.vlc") == "Videolan")
        #expect(LeftoverFinder.title(for: "com.ultracode.ai.ShipIt") == "Ultracode")
        #expect(LeftoverFinder.title(for: "com.sonicwall.SonicWALL-Mobile-Connect.extension") == "SonicWALL-Mobile-Connect")
        #expect(LeftoverFinder.plainID("243LU875E5.groups.com.apple.podcasts") == "com.apple.podcasts")
        #expect(LeftoverFinder.likeliest(["Grok Build", "Cursor"], for: "/Users/me/.cursor") == "Cursor")
        #expect(LeftoverFinder.likeliest(["Grok Build", "Cursor"], for: "/Users/me/.thing") == "Grok Build")
        #expect(LeftoverFinder.title(for: "com.example.Paint") == "Paint")
        let names = CaskNames(CaskBook(casks: [CaskBook.Cask(token: "t", apps: ["Thing Pro.app"],
                                                             paths: ["~/Library/Caches/org.gone.Thing"])]))
        #expect(names.app(for: "org.gone.Thing.helper") == "Thing Pro")
        #expect(InstalledClaims.vendor("com.Google.Chrome") == "com.google")
        #expect(LeftoverFinder.plainID("group.com.docker") == "com.docker")
        #expect(LeftoverFinder.plainID("2DC432GLL2.com.openai.sky") == "com.openai.sky")
        #expect(LeftoverFinder.plainID("com.example.Paws") == "com.example.Paws")
    }

    @Test("Removing checks each again: what an app now has stays; the rest goes, the daemon stopped first")
    func removes() throws {
        let apps = try AppFixture()
        try Self.gone(apps)
        let finder = Self.finder(apps)
        let found = finder.scan(installed: Self.installed(apps))
        let orders = AdminPaths()
        let removal = LeftoverRemoval(finder: finder, remover: apps.remover(), admin: { order in
            orders.add(order.stops + order.requests.map(\.path))
            return Remover.Outcome()
        })
        // Gone is back, as far as its caches go: an installed app with that bundle ID.
        var back = Self.installed(apps)
        let returned = try AppFixture.app(at: apps.system + "/Applications/Gone.app", id: "org.gone.Thing", name: "Gone")
        back.add(try #require(AppBundle.read(returned)))
        let ids = found.groups.flatMap(\.items).map(\.id)
        var report = try removal.remove(found, chosen: ids, installed: back, ledger: nil)
        #expect(report.trashedItems == 1)
        #expect(!apps.fixture.exists("Library/Application Support/GoneData"))
        #expect(apps.fixture.exists("Library/Caches/org.gone.Thing"))
        #expect(report.skipped.count == 7)

        // Gone again: what it left goes, and its daemon is stopped before the admin tool deletes it.
        let again = finder.scan(installed: Self.installed(apps))
        report = try removal.remove(again, chosen: again.groups.flatMap(\.items).map(\.id), installed: Self.installed(apps),
                                    ledger: nil)
        #expect(report.trashedItems == 5)
        #expect(!apps.fixture.exists("Library/Caches/org.gone.Thing"))
        let daemon = apps.system + "/Library/LaunchDaemons/org.gone.Thing.helper.plist"
        #expect(orders.all.last?.first == daemon)
        #expect(orders.all.last?.contains(apps.system + "/Library/PrivilegedHelperTools/org.gone.Thing.helper") == true)
    }

    @Test("An app that just went leaves what the uninstaller finds for it, even what's new, and even beside its maker's other apps")
    func goneApp() throws {
        let apps = try AppFixture()
        let files = apps.finder().files(of: apps.paws, signing: apps.signing, claims: apps.claims).filter { $0.kind != .app }
        try FileManager.default.removeItem(atPath: apps.paws.path)
        let found = AppRemoval(finder: apps.finder(), remover: apps.remover(), measuresClones: false)
            .results(for: apps.paws, files: files)
        let groups = LeftoverFinder.groups(forGone: "Paws", found: found)
        let mine = try #require(groups.first)
        #expect(mine.id == LeftoverFinder.goneGroup + "paws")
        #expect(mine.title == "Paws")
        #expect(mine.removal == .trash)
        let items = groups.flatMap(\.items)
        #expect(!items.contains { $0.path == apps.paws.path })
        // Ticked as the uninstaller would have, though everything is new.
        let ticked = Set(found.groups.filter { $0.id != AppFileKind.app.rawValue }.flatMap(\.items).filter(\.selected).map(\.path))
        #expect(Set(items.filter(\.selected).map(\.path)) == ticked)
        let cache = apps.home + "/Library/Caches/com.example.Paws"
        #expect(ticked.contains(cache))

        // Other is from the same maker: that keeps a scan from offering Paws' files, but not what Paws just left.
        let installed = InstalledClaims(apps: [apps.other])
        let finder = Self.finder(apps)
        #expect(!finder.stillLeftOver(cache, installed: installed))
        #expect(finder.stillLeftOver(cache, installed: installed, goneApp: true))

        // A scan's own find of the same thing gives way to the app's group.
        let scanned = ResultGroup(id: "leftovers:paws", title: "Paws", description: "", removal: .trash, needsAdmin: false,
                                  items: [ResultItem(id: cache, path: cache, name: "com.example.Paws", bytes: 1, files: 1,
                                                     modified: nil, selected: true, device: 0, inode: 0)])
        let merged = LeftoverFinder.merge(groups, into: [scanned])
        #expect(merged.map(\.id) == groups.map(\.id))

        let report = try LeftoverRemoval(finder: finder, remover: apps.remover())
            .remove(ToolResults(tool: .leftovers, scannedAt: Date(), groups: merged), chosen: Array(ticked),
                    installed: installed, ledger: nil)
        #expect(!apps.fixture.exists("Library/Caches/com.example.Paws"))
        #expect(report.trashedItems > 0)
    }

    @Test("Installers for installed apps are offered, ticked, with the app they installed")
    func installers() {
        let item = DownloadItem(path: "/Users/me/Downloads/Paws-1.0.dmg", isFolder: false, allocated: 90_000_000,
                                privateSize: 90_000_000, files: 1, group: .installers, suggested: false,
                                relatedTo: "Paws", added: nil, lastOpened: nil, modified: Date(), device: 1, inode: 2)
        let other = DownloadItem(path: "/Users/me/Downloads/notes.pdf", isFolder: false, allocated: 1000, privateSize: nil,
                                 files: 1, group: .oldAndLarge, suggested: false, added: nil, lastOpened: nil,
                                 modified: Date(), device: 1, inode: 3)
        let group = LeftoverRemoval.installers([DownloadsScan(folder: "/Users/me/Downloads", scannedAt: Date(),
                                                              items: [item, other])])
        #expect(group?.items.map(\.name) == ["Paws-1.0.dmg"])
        #expect(group?.items.first?.selected == true)
        #expect(group?.items.first?.note == "Paws is installed already.")
        #expect(LeftoverRemoval.installers([]) == nil)
    }
}

/// The admin batches a test was asked for, each as its stops then its paths.
final class AdminPaths: @unchecked Sendable {
    private let lock = NSLock()
    private var orders: [[String]] = []
    func add(_ order: [String]) { lock.withLock { orders.append(order) } }
    var all: [[String]] { lock.withLock { orders } }
}
