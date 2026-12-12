import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Every Cleanup tool's rules")
struct CleanupToolsTests {
    @Test("Erasing is only for what's directly in the person's own Trash, and is never ticked to begin with")
    func eraseRules() throws {
        let fixture = try Fixture()
        let environment = PathEnvironment(home: fixture.home, temporary: fixture.root + "/tmp",
                                          cache: fixture.root + "/cache", user: 501)
        func allowed(_ paths: [String], scope: Rule.Scope = .item, regenerable: Bool = false,
                     autoSelect: Bool = false) -> Bool {
            let rule = Rule(id: "erase", tool: .trashBins, title: "T", description: "D", paths: paths, scope: scope,
                            regenerable: regenerable, autoSelect: autoSelect, removal: .erase)
            return (try? RuleBook(rules: [rule], environment: environment, neverTouch: fixture.neverTouch)) != nil
        }
        #expect(allowed(["~/.Trash/*", "~/.Trash/.[!.]*"]))
        #expect(allowed(["/Volumes/*/.Trashes/$UID/*"]))
        #expect(!allowed(["~/.Trash/*"], regenerable: true, autoSelect: true))
        #expect(!allowed(["~/.Trash"], scope: .contents))
        #expect(!allowed(["~/.Trash/*/*"]))
        #expect(!allowed(["~/Library/Caches/*"]))
        #expect(!allowed(["/Volumes/*/.Trashes/0/*"]))
        #expect(!allowed(["/Volumes/*/.Trashes/*/*"]))
        #expect(!allowed(["/Volumes/*/Trashes/$UID/*"]))
        #expect(RuleBook.isInTrash("/Volumes/Drive/.Trashes/$UID/x", environment: environment))
        #expect(environment.resolve("/Volumes/Drive/.Trashes/$UID/*") == "/Volumes/Drive/.Trashes/501/*")
    }

    @Test("Each tool has rules, each rule a symbol, and only what's regenerable is deleted or ticked")
    func bundled() throws {
        let book = try Fixture().bundledRules()
        for tool in Tool.cleanup { #expect(!book.rules(for: tool).isEmpty, "\(tool)") }
        for rule in book.rules {
            #expect(rule.symbol != nil, "\(rule.id)")
            if rule.removal == .delete || rule.autoSelect { #expect(rule.regenerable, "\(rule.id)") }
            if rule.removal == .erase { #expect(rule.tool == .trashBins, "\(rule.id)") }
        }
    }

    /// A made-up name each part of a pattern matches.
    static func example(_ part: Substring) -> String {
        part.replacingOccurrences(of: "[0-9]", with: "1").replacingOccurrences(of: "[!.]", with: "a")
            .replacingOccurrences(of: "*", with: "z").replacingOccurrences(of: "?", with: "q")
    }

    @Test("No two rules ever offer the same thing, or something inside what another offers")
    func noOverlaps() throws {
        let fixture = try Fixture()
        let book = try fixture.bundledRules()
        // Something old where every pattern in the home folder points. Tools' own clean-ups ask the tool instead.
        for rule in book.rules where rule.command == nil {
            for pattern in rule.paths where pattern.hasPrefix("~/") {
                let parts = pattern.dropFirst(2).split(separator: "/").map(Self.example)
                let path = parts.joined(separator: "/")
                let file = rule.scope == .item ? try fixture.file(path) : try fixture.file(path + "/old")
                // Random bytes are a broken property list already; a broken launch agent names a program that's gone.
                if rule.condition == .missingProgram {
                    try PropertyListSerialization.data(fromPropertyList: ["Program": fixture.root + "/gone"], format: .xml,
                                                       options: 0).write(to: URL(fileURLWithPath: file))
                }
                try fixture.age(file, 400 * Fixture.day)
            }
        }
        let scanner = RuleScanner(book: book, environment: fixture.environment, neverTouch: fixture.neverTouch,
                                  measuresClones: false)
        var offered: [(rule: String, path: String)] = []
        for tool in Tool.cleanup {
            for group in scanner.scan(tool).groups {
                for item in group.items where item.path.hasPrefix(fixture.root + "/") {
                    offered.append((group.id, item.path))
                }
            }
        }
        // Every rule found what was made for it.
        let found = Set(offered.map(\.rule))
        for rule in book.rules where rule.command == nil && rule.paths.contains(where: { $0.hasPrefix("~/") }) {
            #expect(found.contains(rule.id), "\(rule.id) found nothing")
        }
        for (index, one) in offered.enumerated() {
            for other in offered[(index + 1)...] where other.rule != one.rule {
                let overlap = one.path == other.path || other.path.hasPrefix(one.path + "/")
                    || one.path.hasPrefix(other.path + "/")
                #expect(!overlap, "\(one.rule) and \(other.rule) both offer \(one.path) / \(other.path)")
            }
        }
    }

    @Test("Items are named from a property list inside them, or after the app they belong to")
    func names() throws {
        let fixture = try Fixture()
        let backup = try fixture.folder("Library/Application Support/MobileSync/Backup/00008110-AAAA")
        try fixture.file("Library/Application Support/MobileSync/Backup/00008110-AAAA/Manifest.db")
        try (["Device Name": "Pug’s iPhone"] as NSDictionary).write(to: URL(fileURLWithPath: backup + "/Info.plist"))
        try fixture.file("Library/Application Support/MobileSync/Backup/00008110-BBBB/Manifest.db")
        try fixture.file("Library/Developer/Xcode/DerivedData/Paws-abcdef/Build/Products/x", age: 2 * Fixture.day)
        try fixture.file("Library/Developer/Xcode/DerivedData/ModuleCache.noindex/x.pcm")
        try fixture.file("Library/Developer/Xcode/DerivedData/SDKExplicitPrecompiledModules/y.pcm")
        try fixture.file("Library/Developer/Xcode/DerivedData/Empty-ghijkl/Build/nothing", bytes: 0)
        let book = try fixture.bundledRules()
        func scanner(xcodeOpen: Bool) -> RuleScanner {
            RuleScanner(book: book, environment: fixture.environment, neverTouch: fixture.neverTouch,
                        isRunning: { xcodeOpen && $0 == "com.apple.dt.Xcode" },
                        appName: { $0 == "com.apple.dt.Xcode" ? "Xcode" : nil }, measuresClones: false)
        }
        let backups = try #require(scanner(xcodeOpen: false).scan(.systemJunk).groups.first { $0.id == "ios-backups" })
        #expect(backups.removal == .trash)
        #expect(Set(backups.items.map(\.name)) == ["Pug’s iPhone", "00008110-BBBB"])
        #expect(!backups.items.contains { $0.selected })

        let developer = scanner(xcodeOpen: false).scan(.developerJunk)
        let built = try #require(developer.groups.first { $0.id == "xcode-derived-data" })
        #expect(built.items.map(\.name) == ["Xcode · Paws-abcdef"])
        #expect(built.items[0].app == "com.apple.dt.Xcode")
        #expect(built.items[0].selected)
        // Shared between projects, so it's Xcode's caches', not one project's.
        let caches = try #require(developer.groups.first { $0.id == "xcode-caches" })
        #expect(Set(caches.items.map { ($0.path as NSString).lastPathComponent })
            == ["ModuleCache.noindex", "SDKExplicitPrecompiledModules"])
        let open = try #require(scanner(xcodeOpen: true).scan(.developerJunk).groups.first { $0.id == "xcode-derived-data" })
        #expect(open.items[0].blockedBy == "Xcode")
        #expect(!open.items[0].selected)
    }

    @Test("Emptying the Trash erases what's in it, never the Trash itself, and nothing can be put back")
    func emptyTrash() throws {
        let fixture = try Fixture()
        try fixture.file(".Trash/Screen Recording.mov", bytes: 32 * 1024)
        try fixture.file(".Trash/.hidden-note")
        try fixture.file(".Trash/Old Folder/inside/deep.txt")
        try fixture.file(".Trash/.DS_Store")
        try fixture.file(".Trash/empty.txt", bytes: 0)
        let scanner = try RuleScanner(book: fixture.bundledRules(), environment: fixture.environment,
                                      neverTouch: fixture.neverTouch, measuresClones: false)
        let results = scanner.scan(.trashBins)
        let trash = try #require(results.groups.first { $0.id == "trash" })
        #expect(trash.removal == .erase)
        // Even what's empty: emptying the Trash takes everything.
        #expect(Set(trash.items.map(\.name)) == [".hidden-note", "Old Folder", "Screen Recording.mov", "empty.txt"])
        #expect(!trash.items.contains { $0.selected })
        let ledger = try Ledger(file: nil)
        // Only this pretend Mac's Trash: the scan also looks in the Trash on real drives, which stays as it is.
        let chosen = trash.items.map(\.id)
        let report = try RuleCleaner(scanner: scanner, remover: fixture.remover())
            .clean(results, chosen: chosen, ledger: ledger)
        #expect(report.skipped.isEmpty)
        #expect(report.trashedItems == 0)
        #expect(report.freed >= 32 * 1024)
        #expect(fixture.exists(".Trash"))
        #expect(fixture.exists(".Trash/.DS_Store"))
        #expect(!fixture.exists(".Trash/Screen Recording.mov"))
        #expect(!fixture.exists(".Trash/Old Folder"))
        #expect(!fixture.exists(".Trash/.hidden-note"))
        #expect(!fixture.exists(".Trash/empty.txt"))
        #expect(try ledger.page().entries[0].trashed.isEmpty)
    }

    @Test("Mail's copies of attachments go to the Trash, but its mail never does")
    func mail() throws {
        let fixture = try Fixture()
        let downloads = "Library/Containers/com.apple.mail/Data/Library/Mail Downloads"
        try fixture.file("\(downloads)/4F1C-AB/Invoice.pdf", age: 45 * Fixture.day)
        try fixture.file("\(downloads)/9D2E-CD/Today.pdf")
        try fixture.file("Library/Containers/com.apple.mail/Data/Library/Mail/V10/x.emlx", age: 400 * Fixture.day)
        let scanner = try RuleScanner(book: fixture.bundledRules(), environment: fixture.environment,
                                      neverTouch: fixture.neverTouch, measuresClones: false)
        let results = scanner.scan(.mailAttachments)
        #expect(results.groups.flatMap(\.items).map(\.name) == ["Invoice.pdf"])
        #expect(results.groups.first?.removal == .trash)
        #expect(fixture.neverTouch.reason(for: fixture.path("Library/Containers/com.apple.mail/Data/Library/Mail/V10"))
            != nil)
    }
}
