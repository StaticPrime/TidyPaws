import Foundation
import Testing
@testable import TidyPawsKit

@Suite("System Junk, from scan to clean-up")
struct ScanAndCleanTests {
    /// A Library with what the shipped rules should offer, and what they never should.
    func junk(_ fixture: Fixture) throws {
        try fixture.file("Library/Caches/com.example.app/Cache.db", bytes: 64 * 1024)
        try fixture.file("Library/Caches/com.example.app/fsCachedData/1", bytes: 16 * 1024)
        try fixture.file("Library/Caches/com.running.app/data", bytes: 8 * 1024)
        try fixture.file("Library/Caches/com.apple.Safari/Cache.db")
        try fixture.file("Library/Caches/com.spotify.client/Storage/song")
        try fixture.file("Library/Caches/com.pugglesoft.HealthyPaws/x")
        try fixture.file("Library/Caches/1Password/x")
        try fixture.file("Library/Caches/Homebrew/downloads/x")
        try fixture.file("Library/Caches/com.avg.hub.alpha/x")
        try fixture.file("Library/Caches/dotslash/x")
        try fixture.folder("Library/Caches/com.empty.app/Nothing")
        try fixture.file("Library/Logs/old.log", age: 40 * Fixture.day)
        try fixture.file("Library/Logs/new.log")
        try fixture.file("Library/Logs/App/a.log", age: 40 * Fixture.day)
        try fixture.file("Library/Logs/App/b.log")
        try fixture.file("Library/Logs/DiagnosticReports/Old_2026-01-01.ips", age: 60 * Fixture.day)
        try fixture.file("Library/Logs/DiagnosticReports/New_2026-12-10.ips")
    }

    func scanner(_ fixture: Fixture, settings: TidySettings = TidySettings()) throws -> RuleScanner {
        try RuleScanner(book: fixture.bundledRules(), environment: fixture.environment, neverTouch: fixture.neverTouch,
                        settings: settings, isRunning: { $0 == "com.running.app" },
                        appName: { $0 == "com.running.app" ? "Running App" : nil })
    }

    @Test("Offers what the rules name, measured, and nothing they leave alone")
    func scan() throws {
        let fixture = try Fixture()
        try junk(fixture)
        let results = try scanner(fixture).scan(.systemJunk)
        let caches = try #require(results.groups.first { $0.id == "user-caches" })
        #expect(caches.items.map(\.name) == ["com.example.app", "Running App"])
        let example = caches.items[0]
        #expect(example.files == 2)
        #expect(example.bytes >= 80 * 1024)
        #expect(example.selected)
        let running = caches.items[1]
        #expect(running.blockedBy == "Running App")
        #expect(!running.selected)
        let logs = try #require(results.groups.first { $0.id == "user-logs" })
        #expect(Set(logs.items.map(\.name)) == ["old.log", "App"])
        #expect(logs.items.first { $0.name == "App" }?.files == 1)
        let reports = try #require(results.groups.first { $0.id == "crash-reports" })
        #expect(reports.items.map(\.name) == ["Old_2026-01-01.ips"])
        // Safari's cache has a rule of its own, as Safari has to be closed.
        #expect(results.groups.first { $0.id == "safari-cache" }?.items.count == 1)
        #expect(results.unreadable.isEmpty)
        #expect(!results.isPartial)
        // Only this pretend Mac's: the rules for every account look in the real Mac's system folders.
        #expect(results.groups.flatMap(\.items).filter { $0.path.hasPrefix(fixture.root + "/") }.count == 6)
    }

    @Test("The Ignore List, and stopping part way")
    func ignoreAndStop() throws {
        let fixture = try Fixture()
        try junk(fixture)
        var settings = TidySettings()
        settings.ignored = [fixture.path("Library/Caches/com.example.app")]
        let results = try scanner(fixture, settings: settings).scan(.systemJunk)
        #expect(!results.groups.flatMap(\.items).contains { $0.name == "com.example.app" })
        let stopped = try scanner(fixture).scan(.systemJunk, shouldStop: { true })
        #expect(stopped.isPartial)
        #expect(stopped.groups.isEmpty)
    }

    @Test("Cleans what was chosen, writes it down first, and refuses what can't go yet")
    func clean() throws {
        let fixture = try Fixture()
        try junk(fixture)
        let scanner = try scanner(fixture)
        let results = scanner.scan(.systemJunk)
        let ledger = try Ledger(file: nil)
        // Only this pretend Mac's items: what the rules for every account find on the real Mac stays as it is.
        let chosen = results.groups.flatMap(\.items).filter { $0.path.hasPrefix(fixture.root + "/") }.map(\.id)
            + ["user-caches:/nowhere"]
        let report = try RuleCleaner(scanner: scanner, remover: fixture.remover())
            .clean(results, chosen: chosen, ledger: ledger)
        #expect(report.freed >= 80 * 1024)
        #expect(report.removedFiles == 6)
        #expect(report.trashedItems == 0)
        #expect(Set(report.skipped.map(\.reason)) == ["Quit Running App first, then clean again.",
                                                      RuleCleaner.unknownReason])
        #expect(fixture.exists("Library/Caches/com.example.app"))
        #expect(!fixture.exists("Library/Caches/com.example.app/Cache.db"))
        #expect(!fixture.exists("Library/Caches/com.example.app/fsCachedData"))
        #expect(fixture.exists("Library/Caches/com.running.app/data"))
        #expect(fixture.exists("Library/Caches/com.apple.Safari"))
        #expect(!fixture.exists("Library/Caches/com.apple.Safari/Cache.db"))
        #expect(fixture.exists("Library/Caches/com.spotify.client/Storage/song"))
        #expect(fixture.exists("Library/Logs/new.log"))
        #expect(fixture.exists("Library/Logs/App/b.log"))
        #expect(!fixture.exists("Library/Logs/App/a.log"))
        #expect(!fixture.exists("Library/Logs/old.log"))
        #expect(fixture.exists("Library/Logs/DiagnosticReports/New_2026-12-10.ips"))
        #expect(!fixture.exists("Library/Logs/DiagnosticReports/Old_2026-01-01.ips"))
        let page = try ledger.page()
        #expect(page.entries.count == 1)
        #expect(page.entries[0].finished != nil)
        #expect(page.entries[0].planned == 5)
        #expect(page.entries[0].freed == report.freed)
        #expect(page.totals.freed == report.freed)
    }

    @Test("Something no longer matched by its rule isn't removed")
    func ruleStillMatches() throws {
        let fixture = try Fixture()
        try junk(fixture)
        let scanner = try scanner(fixture)
        var results = scanner.scan(.systemJunk)
        // A result changed on its way: it now names a folder the rule never would.
        let target = try fixture.file("Documents/precious")
        results.groups[0].items[0].path = fixture.path("Documents")
        let id = results.groups[0].items[0].id
        let report = try RuleCleaner(scanner: scanner, remover: fixture.remover())
            .clean(results, chosen: [id], ledger: nil)
        #expect(report.skipped.count == 1)
        #expect(Walker.Item.at(target) != nil)
    }
}
