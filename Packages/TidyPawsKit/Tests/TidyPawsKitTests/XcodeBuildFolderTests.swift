import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Xcode's build folders, wherever they're kept")
struct XcodeBuildFolderTests {
    /// A build folder as Xcode or `xcodebuild -derivedDataPath` leaves it, for the project at `workspace`.
    @discardableResult
    func buildFolder(_ fixture: Fixture, _ relative: String, for workspace: String, extra: [String] = []) throws -> String {
        let folder = fixture.path(relative)
        for file in ["Build/Products/Debug/App.app/Contents/MacOS/App", "Logs/Build/LogStoreManifest.plist",
                     "ModuleCache.noindex/Swift.pcm"] + extra {
            try fixture.file(folder + "/" + file, bytes: 16 * 1024)
        }
        try (["WorkspacePath": workspace, "LastAccessedDate": Date()] as NSDictionary)
            .write(to: URL(fileURLWithPath: folder + "/info.plist"))
        return folder
    }

    func scanner(_ fixture: Fixture, personalFolders: Bool = true) throws -> RuleScanner {
        try RuleScanner(book: fixture.bundledRules(), environment: fixture.environment, neverTouch: fixture.neverTouch,
                        appName: { $0 == "com.apple.dt.Xcode" ? "Xcode" : nil }, measuresClones: false,
                        readsPersonalFolders: personalFolders)
    }

    func found(_ scanner: RuleScanner) -> [String: ResultItem] {
        let group = scanner.scan(.developerJunk).groups.first { $0.id == "xcode-derived-data" }
        return Dictionary(uniqueKeysWithValues: (group?.items ?? []).map { ($0.path, $0) })
    }

    @Test("Found in project folders and where Xcode's settings say, named after their project, and only if Xcode's")
    func found() throws {
        let fixture = try Fixture()
        try fixture.file("Library/Developer/Xcode/DerivedData/Paws-abcdef/Build/Products/x")
        let inProject = try buildFolder(fixture, "GitHub/Paws/build/DerivedData",
                                        for: fixture.path("GitHub/Paws/Paws.xcodeproj"))
        let deeper = try buildFolder(fixture, "Work/Clients/Kennel/DerivedData/Kennel-qwerty",
                                     for: fixture.path("Work/Clients/Kennel/Kennel.xcworkspace"))
        // Xcode's settings may name a folder of its own for them, on another drive say.
        let custom = fixture.root + "/Fast/DerivedData"
        let elsewhere = try buildFolder(fixture, custom + "/Bones-zxcvbn", for: "/Volumes/Work/Bones/Package")
        try fixture.file(custom + "/ModuleCache.noindex/Shared.pcm")
        try fixture.folder("Library/Preferences")
        try (["IDECustomDerivedDataLocation": custom] as NSDictionary)
            .write(to: URL(fileURLWithPath: fixture.path("Library/Preferences/com.apple.dt.Xcode.plist")))

        // Not Xcode's alone: a project built into its own folder, and a folder whose info.plist names no project.
        try buildFolder(fixture, "GitHub/Odd", for: fixture.path("GitHub/Odd/Odd.xcodeproj"), extra: ["Sources/main.swift"])
        try fixture.file("GitHub/Plain/Build/x")
        try (["CFBundleName": "Plain"] as NSDictionary).write(to: URL(fileURLWithPath: fixture.path("GitHub/Plain/info.plist")))
        // Never looked for: what's hidden, and what's inside an app.
        try buildFolder(fixture, ".cache/xcode/DerivedData", for: fixture.path("GitHub/Paws/Paws.xcodeproj"))
        try buildFolder(fixture, "Apps/Tool.app/Contents/DerivedData", for: fixture.path("GitHub/Paws/Paws.xcodeproj"))

        let items = try found(scanner(fixture))
        #expect(Set(items.keys) == [fixture.path("Library/Developer/Xcode/DerivedData/Paws-abcdef"), inProject, deeper,
                                    elsewhere])
        #expect(items[fixture.path("Library/Developer/Xcode/DerivedData/Paws-abcdef")]?.name == "Xcode · Paws-abcdef")
        #expect(items[inProject]?.name == "Xcode · Paws")
        #expect(items[deeper]?.name == "Xcode · Kennel")
        #expect(items[elsewhere]?.name == "Xcode · Package")
        #expect(items.values.allSatisfy { $0.selected })
        #expect([inProject, deeper, elsewhere].allSatisfy { (items[$0]?.bytes ?? 0) >= 3 * 16 * 1024 })
    }

    @Test("Desktop, Documents and Downloads only with Full Disk Access, as macOS would ask otherwise")
    func personalFolders() throws {
        let fixture = try Fixture()
        let documents = try buildFolder(fixture, "Documents/Paws/DerivedData",
                                        for: fixture.path("Documents/Paws/Paws.xcodeproj"))
        let developer = try buildFolder(fixture, "Developer/Paws/DerivedData",
                                        for: fixture.path("Developer/Paws/Paws.xcodeproj"))
        #expect(Set(try found(scanner(fixture)).keys) == [documents, developer])
        #expect(Set(try found(scanner(fixture, personalFolders: false)).keys) == [developer])
    }

    @Test("What was found goes whole, and only while it's still nothing but Xcode's")
    func clean() throws {
        let fixture = try Fixture()
        let paws = try buildFolder(fixture, "GitHub/Paws/build/DerivedData", for: fixture.path("GitHub/Paws/Paws.xcodeproj"))
        let kennel = try buildFolder(fixture, "GitHub/Kennel/build/DerivedData",
                                     for: fixture.path("GitHub/Kennel/Kennel.xcodeproj"))
        try fixture.file("GitHub/Paws/Paws.xcodeproj/project.pbxproj")
        let scanner = try scanner(fixture)
        let results = scanner.scan(.developerJunk)
        let ids = results.groups.flatMap(\.items).filter { $0.path == paws || $0.path == kennel }.map(\.id)
        #expect(ids.count == 2)
        // Something of the person's put in one since the scan.
        try fixture.file("GitHub/Kennel/build/DerivedData/notes.txt")

        let report = try RuleCleaner(scanner: scanner, remover: fixture.remover()).clean(results, chosen: ids, ledger: nil)
        #expect(!fixture.exists(paws))
        #expect(fixture.exists("GitHub/Paws/Paws.xcodeproj/project.pbxproj"))
        #expect(fixture.exists("GitHub/Paws/build"))
        #expect(fixture.exists("GitHub/Kennel/build/DerivedData/notes.txt"))
        #expect(report.skipped.map(\.path) == [kennel])
        #expect(report.skipped.map(\.reason) == [RuleCleaner.ruleReason])
    }
}
