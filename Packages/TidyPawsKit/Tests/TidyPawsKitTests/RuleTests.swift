import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Rules")
struct RuleTests {
    @Test("The rules TidyPaws ships with all pass the rules for rules, on this Mac")
    func bundledRules() throws {
        let environment = PathEnvironment.current()
        let book = try RuleBook.bundled(environment: environment,
                                        neverTouch: NeverTouch(home: environment.home, extraFolders: environment.folders))
        #expect(!book.rules(for: .systemJunk).isEmpty)
        #expect(book.rule("user-caches")?.scope == .contents)
        for rule in book.rules {
            // Only what's regenerable is deleted or ticked to begin with.
            if rule.removal == .delete || rule.autoSelect { #expect(rule.regenerable, "\(rule.id)") }
        }
    }

    @Test("Left-out fields take the careful choice")
    func carefulDefaults() throws {
        let json = #"{"id": "x", "tool": "systemJunk", "title": "X", "description": "An x.", "paths": ["~/x/*"]}"#
        let rule = try JSONDecoder().decode(Rule.self, from: Data(json.utf8))
        #expect(rule.scope == .item)
        #expect(rule.removal == .trash)
        #expect(!rule.regenerable && !rule.autoSelect && !rule.needsAdmin && !rule.ownerFromName)
        #expect(rule.exclude.isEmpty && rule.owners.isEmpty && rule.olderThanDays == nil)
    }

    @Test("Rules that break the rules for rules stop every rule being used")
    func refused() throws {
        let fixture = try Fixture()
        func check(_ rule: Rule) -> Bool {
            (try? RuleBook(rules: [rule], environment: fixture.environment, neverTouch: fixture.neverTouch)) == nil
        }
        func rule(id: String = "fine", paths: [String] = ["~/Library/Caches/*"], scope: Rule.Scope = .item,
                  olderThanDays: Int? = nil, regenerable: Bool = false, autoSelect: Bool = false,
                  removal: Rule.Removal = .trash) -> Rule {
            Rule(id: id, tool: .systemJunk, title: "T", description: "D", paths: paths, scope: scope,
                 olderThanDays: olderThanDays, regenerable: regenerable, autoSelect: autoSelect, removal: removal)
        }
        #expect(!check(rule()))
        #expect(check(rule(id: "Not Fine")))
        #expect(check(rule(paths: [])))
        #expect(check(rule(autoSelect: true)))
        #expect(check(rule(removal: .delete)))
        #expect(check(rule(scope: .contents)))
        #expect(check(rule(olderThanDays: 0)))
        #expect(check(rule(paths: ["Library/Caches/*"])))
        #expect(check(rule(paths: ["~/Library/Caches/../../.ssh/*"])))
        #expect(check(rule(paths: ["~/.ssh/*"])))
        #expect(check(rule(paths: ["~/Library/Keychains/*"])))
        #expect(check(rule(paths: ["/System/Library/Caches/*"])))
        #expect(check(rule(paths: ["~/Library/Caches"])))
        #expect(check(rule(paths: ["~/Library/Caches/com.pugglesoft.TidyPaws"])))
        let twice = rule()
        #expect((try? RuleBook(rules: [twice, twice], environment: fixture.environment,
                               neverTouch: fixture.neverTouch)) == nil)
    }

    @Test("A missing or broken rules file means no rules at all")
    func brokenFiles() throws {
        let fixture = try Fixture()
        let folder = try fixture.folder("/" + fixture.root + "/rules")
        #expect(throws: RuleBook.Problem.self) {
            try RuleBook.load(folder: URL(fileURLWithPath: folder), environment: fixture.environment,
                              neverTouch: fixture.neverTouch)
        }
        try Data("{ \"rules\": [ { \"id\": \"x\" } ] }".utf8).write(to: URL(fileURLWithPath: folder + "/bad.json"))
        #expect(throws: RuleBook.Problem.self) {
            try RuleBook.load(folder: URL(fileURLWithPath: folder), environment: fixture.environment,
                              neverTouch: fixture.neverTouch)
        }
    }

    @Test("Patterns find what's on disk, never through a link, and not dot files unless asked")
    func patterns() throws {
        let fixture = try Fixture()
        try fixture.file("Library/Caches/com.one.app/a")
        try fixture.file("Library/Caches/com.two.app/b")
        try fixture.file("Library/Caches/.hidden/c")
        try fixture.file("Library/Caches/plain-file")
        try fixture.file("/\(fixture.root)/elsewhere/secret")
        symlink(fixture.root + "/elsewhere", fixture.path("Library/Caches/com.link.app"))
        var unreadable: [String] = []
        let found = PathPattern.expand("~/Library/Caches/*", in: fixture.environment, unreadable: &unreadable)
        let names = found.map { ($0 as NSString).lastPathComponent }
        #expect(names == ["com.one.app", "com.two.app", "plain-file"])
        #expect(unreadable.isEmpty)
        // Nothing is reached through the link, even by naming what's past it.
        #expect(PathPattern.expand("~/Library/Caches/com.link.app/*", in: fixture.environment, unreadable: &unreadable)
            .isEmpty)
        #expect(PathPattern.expand("~/Library/Caches/.*", in: fixture.environment, unreadable: &unreadable)
            .map { ($0 as NSString).lastPathComponent } == [".hidden"])
        #expect(PathPattern.expand("$TMPDIR/*", in: fixture.environment, unreadable: &unreadable).isEmpty)
        #expect(PathPattern.expand("nowhere/*", in: fixture.environment, unreadable: &unreadable).isEmpty)
    }

    @Test("Folders that can't be looked in are noted, not taken for empty")
    func unreadableFolders() throws {
        let fixture = try Fixture()
        let locked = try fixture.folder("Library/Caches/com.closed.app")
        try fixture.file("Library/Caches/com.closed.app/inside")
        chmod(locked, 0)
        defer { chmod(locked, 0o755) }
        var unreadable: [String] = []
        let found = PathPattern.expand("~/Library/Caches/*/*", in: fixture.environment, unreadable: &unreadable)
        #expect(found.isEmpty)
        #expect(unreadable == [locked])
    }

    @Test("Whether a path is one a pattern names")
    func matching() throws {
        let fixture = try Fixture()
        let environment = fixture.environment
        #expect(PathPattern.matches(path: fixture.path("Library/Caches/com.x"), pattern: "~/Library/Caches/*",
                                    in: environment))
        #expect(!PathPattern.matches(path: fixture.path("Library/Caches/com.x/y"), pattern: "~/Library/Caches/*",
                                     in: environment))
        #expect(!PathPattern.matches(path: fixture.path("Library/Caches/.x"), pattern: "~/Library/Caches/*",
                                     in: environment))
        #expect(!PathPattern.matches(path: fixture.path("Library/Logs/x"), pattern: "~/Library/Caches/*",
                                     in: environment))
        #expect(PathPattern.fixedStart(of: "~/Library/Logs/*/x", in: environment) == fixture.path("Library/Logs"))
        #expect(PathPattern.fixedStart(of: "$CACHEDIR/x", in: environment) == fixture.root + "/cache/x")
    }
}
