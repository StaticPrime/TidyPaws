import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Rules with a condition")
struct ConditionTests {
    func write(_ list: Any, to path: String, format: PropertyListSerialization.PropertyListFormat = .xml) throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: list, format: format, options: 0)
            .write(to: URL(fileURLWithPath: path))
    }

    @Test("A property list is broken only when it can be read and doesn't make sense")
    func brokenPropertyList() throws {
        let fixture = try Fixture()
        let broken = Rule.Condition.brokenPropertyList
        let good = fixture.path("Library/Preferences/com.example.Good.plist")
        try write(["key": "value"], to: good)
        let binary = fixture.path("Library/Preferences/com.example.Binary.plist")
        try write(["key": 1], to: binary, format: .binary)
        let damaged = fixture.path("Library/Preferences/com.example.Damaged.plist")
        try Data("<?xml version=\"1.0\"?><plist><dict><key>cut off".utf8).write(to: URL(fileURLWithPath: damaged))
        let empty = try fixture.file("Library/Preferences/com.example.Empty.plist", bytes: 0)
        let closed = try fixture.file("Library/Preferences/com.example.Closed.plist")
        chmod(closed, 0)
        let link = fixture.path("Library/Preferences/com.example.Link.plist")
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: damaged)
        let folder = try fixture.folder("Library/Preferences/com.example.Folder.plist")

        #expect(!broken.holds(at: good))
        #expect(!broken.holds(at: binary))
        #expect(broken.holds(at: damaged))
        #expect(!broken.holds(at: empty))
        #expect(!broken.holds(at: closed))
        #expect(!broken.holds(at: link))
        #expect(!broken.holds(at: folder))
        #expect(!broken.holds(at: fixture.path("Library/Preferences/nothing.plist")))
    }

    @Test("A launch agent is broken only when the program it names, by its full path, is gone")
    func missingProgram() throws {
        let fixture = try Fixture()
        let missing = Rule.Condition.missingProgram
        let program = try fixture.file("Applications/Tool.app/Contents/MacOS/Tool")
        func agent(_ name: String, _ job: [String: Any]) throws -> String {
            let path = fixture.path("Library/LaunchAgents/\(name).plist")
            try write(job, to: path)
            return path
        }
        let present = try agent("present", ["Label": "present", "ProgramArguments": [program, "--wake"]])
        let gone = try agent("gone", ["Label": "gone", "ProgramArguments": [fixture.path("Gone.app/Contents/MacOS/Gone")]])
        let goneProgram = try agent("program", ["Label": "program", "Program": fixture.path("bin/gone"),
                                                "ProgramArguments": [program]])
        let placeholder = try agent("placeholder", [:])
        let relative = try agent("relative", ["Label": "relative", "Program": "bin/gone"])
        let drive = try agent("drive", ["Label": "drive", "Program": "/Volumes/TidyPawsNoSuchDrive/tool"])
        let bundled = try agent("bundled", ["Label": "bundled", "BundleProgram": "Contents/MacOS/Gone"])
        let damaged = try fixture.file("Library/LaunchAgents/damaged.plist")

        #expect(!missing.holds(at: present))
        #expect(missing.holds(at: gone))
        #expect(missing.holds(at: goneProgram))
        #expect(!missing.holds(at: placeholder))
        #expect(!missing.holds(at: relative))
        #expect(!missing.holds(at: drive))
        #expect(!missing.holds(at: bundled))
        #expect(!missing.holds(at: damaged))
    }

    @Test("Preferences are owned by the app they're named after, per-Mac ones included")
    func owners() {
        let rule = Rule(id: "r", tool: .systemJunk, title: "T", description: "D", paths: ["~/x/*"], ownerFromName: true)
        #expect(rule.owner(of: "com.example.App.plist") == "com.example.App")
        #expect(rule.owner(of: "com.example.App.AE665D48-4A94-548C-8B64-2DBF18FA82A9.plist") == "com.example.App")
        #expect(rule.owner(of: "com.example.App.001122aabbcc.plist") == "com.example.App")
        #expect(rule.owner(of: "com.example.App") == "com.example.App")
        #expect(rule.owner(of: "Some Folder") == nil)
        #expect(rule.owner(of: "plain.plist") == nil || rule.owner(of: "plain.plist") == "plain")
        var unowned = rule
        unowned.ownerFromName = false
        #expect(unowned.owner(of: "com.example.App.plist") == nil)
    }

    @Test("A condition is only for rules that take whole items")
    func checked() throws {
        let fixture = try Fixture()
        func allowed(scope: Rule.Scope) -> Bool {
            let rule = Rule(id: "c", tool: .systemJunk, title: "T", description: "D", paths: ["~/Library/Preferences/*"],
                            scope: scope, regenerable: true, removal: .delete, condition: .brokenPropertyList)
            return (try? RuleBook(rules: [rule], environment: fixture.environment, neverTouch: fixture.neverTouch)) != nil
        }
        #expect(allowed(scope: .item))
        #expect(!allowed(scope: .contents))
        let unknown = Data(#"{"id":"c","tool":"systemJunk","title":"T","description":"D","paths":["~/x"],"condition":"anything"}"#.utf8)
        #expect((try? JSONDecoder().decode(Rule.self, from: unknown)) == nil)
    }

    @Test("System Junk offers broken preferences and login items, and checks again before they go")
    func scanAndClean() throws {
        let fixture = try Fixture()
        try fixture.folder("Library/Preferences")
        let damaged = fixture.path("Library/Preferences/com.example.Damaged.plist")
        try Data("not a property list at all".utf8).write(to: URL(fileURLWithPath: damaged))
        let mended = fixture.path("Library/Preferences/com.example.Mended.plist")
        try Data("also broken, for now".utf8).write(to: URL(fileURLWithPath: mended))
        try write(["key": "value"], to: fixture.path("Library/Preferences/com.example.Fine.plist"))
        try Data("Apple’s own".utf8).write(to: URL(fileURLWithPath: fixture.path("Library/Preferences/com.apple.x.plist")))
        let running = fixture.path("Library/Preferences/com.example.Running.plist")
        try Data("broken and open".utf8).write(to: URL(fileURLWithPath: running))
        let agent = fixture.path("Library/LaunchAgents/com.example.gone.plist")
        try write(["Label": "com.example.gone", "Program": fixture.path("Applications/Gone.app/Contents/MacOS/Gone")],
                  to: agent)
        try write([:], to: fixture.path("Library/LaunchAgents/com.example.placeholder.plist"))

        let scanner = RuleScanner(book: try fixture.bundledRules(), environment: fixture.environment,
                                  neverTouch: fixture.neverTouch, isRunning: { $0 == "com.example.Running" },
                                  appName: { $0 == "com.example.Damaged" ? "Damaged" : nil }, measuresClones: false)
        let results = scanner.scan(.systemJunk)
        let preferences = try #require(results.groups.first { $0.id == "broken-preferences" })
        #expect(Set(preferences.items.map(\.path)) == [damaged, mended, running])
        #expect(preferences.items.first { $0.path == damaged }?.name == "Damaged")
        #expect(preferences.items.first { $0.path == damaged }?.app == "com.example.Damaged")
        #expect(preferences.items.first { $0.path == running }?.blockedBy == "com.example.Running")
        let agents = try #require(results.groups.first { $0.id == "broken-launch-agents" })
        #expect(agents.items.map(\.path) == [agent])
        #expect(agents.items.allSatisfy { !$0.selected })

        // Mended between the scan and the clean: it's no longer broken, so it stays.
        try write(["key": "value"], to: mended)
        let chosen = (preferences.items + agents.items).map(\.id)
        let report = try RuleCleaner(scanner: scanner, remover: fixture.remover())
            .clean(results, chosen: chosen, ledger: nil)
        #expect(report.trashedItems == 2)
        #expect(Walker.Item.at(damaged) == nil)
        #expect(Walker.Item.at(agent) == nil)
        #expect(Walker.Item.at(mended) != nil)
        #expect(Walker.Item.at(running) != nil)
        #expect(Set(report.skipped.map(\.path)) == [mended, running])
    }

    @Test("A browser's cache for one folder is named after the browser alone")
    func browserNames() throws {
        let fixture = try Fixture()
        try fixture.file("Library/Caches/com.apple.Safari/Cache.db")
        try fixture.file("Library/Caches/Google/Chrome/Profile 2/Cache/data_0")
        let scanner = RuleScanner(book: try fixture.bundledRules(), environment: fixture.environment,
                                  neverTouch: fixture.neverTouch, isRunning: { $0 == "com.google.Chrome" },
                                  appName: { ["com.apple.Safari": "Safari", "com.google.Chrome": "Google Chrome"][$0] },
                                  measuresClones: false)
        let results = scanner.scan(.systemJunk)
        let safari = try #require(results.groups.first { $0.id == "safari-cache" })
        #expect(safari.items.map(\.name) == ["Safari"])
        #expect(safari.items.allSatisfy { $0.selected })
        let chrome = try #require(results.groups.first { $0.id == "chrome-cache" })
        #expect(chrome.items.map(\.name) == ["Google Chrome · Profile 2"])
        #expect(chrome.items.allSatisfy { !$0.selected && $0.blockedBy == "Google Chrome" })
    }
}
