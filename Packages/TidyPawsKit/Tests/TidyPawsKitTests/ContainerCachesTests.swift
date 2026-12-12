import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Sandboxed apps' caches")
struct ContainerCachesTests {
    static let app = "com.example.NotesTwo"

    /// Containers of an app, of Apple, of an extension and of a VPN, each with a cache and a document.
    static func containers(_ fixture: Fixture) throws {
        for id in [app, "com.apple.Safari", "0A1B2C3D-1111-2222-3333-444455556666", "com.nordvpn.macos"] {
            try fixture.file("Library/Containers/\(id)/Data/Library/Caches/\(id)/Cache.db", bytes: 8192)
            try fixture.file("Library/Containers/\(id)/Data/Documents/notes.txt")
        }
    }

    @Test("Each app's container caches are offered as one item, named after the app, never Apple's or a VPN's")
    func offered() throws {
        let fixture = try Fixture()
        try Self.containers(fixture)
        let book = try fixture.bundledRules()
        let scanner = RuleScanner(book: book, environment: fixture.environment, neverTouch: fixture.neverTouch,
                                  appName: { $0 == Self.app ? "Notes Two" : nil }, measuresClones: false)
        let results = scanner.scan(.systemJunk)
        let group = try #require(results.groups.first { $0.id == "container-caches" })
        #expect(group.items.map(\.name) == ["Notes Two"])
        let item = group.items[0]
        #expect(item.path == fixture.path("Library/Containers/\(Self.app)/Data/Library/Caches"))
        #expect(item.app == Self.app)
        #expect(item.selected)
        // Not also as App caches, which are in ~/Library/Caches.
        #expect(!results.groups.contains { $0.id != "container-caches" && $0.items.contains { $0.path.contains("/Containers/") } })

        let report = try RuleCleaner(scanner: scanner, remover: fixture.remover()).clean(results, chosen: [item.id],
                                                                                        ledger: nil)
        #expect(report.skipped.isEmpty)
        #expect(report.freed == item.bytes)
        #expect(fixture.exists("Library/Containers/\(Self.app)/Data/Library/Caches"))
        #expect(!fixture.exists("Library/Containers/\(Self.app)/Data/Library/Caches/\(Self.app)"))
        #expect(fixture.exists("Library/Containers/\(Self.app)/Data/Documents/notes.txt"))
        #expect(fixture.exists("Library/Containers/com.apple.Safari/Data/Library/Caches/com.apple.Safari/Cache.db"))
    }

    @Test("An app that's open keeps its container caches until it's closed")
    func open() throws {
        let fixture = try Fixture()
        try Self.containers(fixture)
        let scanner = try RuleScanner(book: fixture.bundledRules(), environment: fixture.environment,
                                      neverTouch: fixture.neverTouch, isRunning: { $0 == Self.app },
                                      appName: { $0 == Self.app ? "Notes Two" : nil }, measuresClones: false)
        let results = scanner.scan(.systemJunk)
        let item = try #require(results.groups.first { $0.id == "container-caches" }?.items.first)
        #expect(item.blockedBy == "Notes Two")
        #expect(!item.selected)
        let report = try RuleCleaner(scanner: scanner, remover: fixture.remover()).clean(results, chosen: [item.id],
                                                                                        ledger: nil)
        #expect(report.skipped.map(\.reason) == ["Quit Notes Two first, then clean again."])
    }

    @Test("Without Full Disk Access, no container is looked inside, and that's said")
    func withoutAccess() throws {
        let fixture = try Fixture()
        try Self.containers(fixture)
        let scanner = try RuleScanner(book: fixture.bundledRules(), environment: fixture.environment,
                                      neverTouch: fixture.neverTouch, measuresClones: false, readsAppContainers: false)
        let results = scanner.scan(.systemJunk)
        #expect(!results.groups.contains { $0.id == "container-caches" })
        #expect(results.unreadable.contains(fixture.path("Library/Containers")))
        let mail = scanner.scan(.mailAttachments)
        #expect(mail.unreadable == [fixture.path("Library/Containers/com.apple.mail/Data/Library/Mail Downloads")])
    }

    @Test("An item's name for its rule is what the pattern's last wildcard stands for")
    func names() throws {
        let fixture = try Fixture()
        let book = try fixture.bundledRules()
        let caches = try #require(book.rule("user-caches"))
        #expect(caches.name(of: fixture.path("Library/Caches/com.example.App"), in: fixture.environment) == "com.example.App")
        let containers = try #require(book.rule("container-caches"))
        let path = fixture.path("Library/Containers/com.example.App/Data/Library/Caches")
        #expect(containers.name(of: path, in: fixture.environment) == "com.example.App")
        #expect(containers.name(of: fixture.path("elsewhere/Caches"), in: fixture.environment) == "Caches")
        let drives = try #require(book.rule("drive-trash"))
        #expect(drives.name(of: "/Volumes/Pug/.Trashes/\(getuid())/old.zip", in: fixture.environment) == "old.zip")
    }

    @Test("The cache folder macOS keeps for each account offers apps' folders, a helper's with its app, never macOS's")
    func cacheFolder() throws {
        let fixture = try Fixture()
        let cache = fixture.environment.cache
        try fixture.file(cache + "/com.example.App/com.apple.metal/16777235_467/functions.data", bytes: 16 * 1024)
        try fixture.file(cache + "/com.example.App.helper.GPU/com.apple.metal/32024/functions.data", bytes: 8192)
        try fixture.file(cache + "/com.apple.iconservices/store.index", bytes: 8192)
        try fixture.file(cache + "/Staged.app/Contents/MacOS/Staged", bytes: 8192)
        try fixture.file(cache + "/AudioComponentRegistrar/registry", bytes: 8192)
        try fixture.file(cache + "/clang/ModuleCache/Foundation-2EMFE4BYMX8B4.swiftmodule", bytes: 8192)
        let book = try fixture.bundledRules()
        let scanner = RuleScanner(book: book, environment: fixture.environment, neverTouch: fixture.neverTouch,
                                  appName: { $0 == "com.example.App" ? "Example" : nil }, measuresClones: false)
        let junk = scanner.scan(.systemJunk)
        let group = try #require(junk.groups.first { $0.id == "app-graphics-caches" })
        #expect(group.items.map(\.name) == ["Example", "Example · helper.GPU"])
        #expect(group.items.allSatisfy { $0.app == "com.example.App" && $0.selected })
        let developer = scanner.scan(.developerJunk)
        let modules = try #require(developer.groups.first { $0.id == "compiler-module-cache" }?.items.first)
        #expect(modules.path == cache + "/clang/ModuleCache")

        // While the app is open, neither its folder nor its helper's may go.
        var open = scanner
        open.isRunning = { $0 == "com.example.App" }
        #expect(open.scan(.systemJunk).groups.first { $0.id == "app-graphics-caches" }?.items
            .allSatisfy { $0.blockedBy == "Example" } == true)

        let rule = try #require(book.rule("app-graphics-caches"))
        #expect(rule.owner(of: "com.example.App.helper.GPU") == "com.example.App")
        #expect(rule.owner(of: "com.example.App.Helper") == "com.example.App")
        #expect(rule.owner(of: "com.example.helperkit") == "com.example.helperkit")
    }
}
