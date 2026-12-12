import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Between the window and the Helper")
struct WireTests {
    @Test("Every command survives the trip, and the command line may only look")
    func commands() {
        let commands: [HelperCommand] = [.watch, .scan(Tool.cleanup), .stop, .results(.systemJunk),
                                         .clean([CleanChoice(tool: .systemJunk, items: ["user-caches:/a"]),
                                                 CleanChoice(tool: .trashBins, items: ["trash:/b"])]),
                                         .dismiss(Tool.cleanup), .activity, .putBack(ids: [1, 2]),
                                         .change(TidySettings()), .checkAccess, .checkForUpdates, .quit]
        for command in commands {
            #expect(Wire.decode(HelperCommand.self, from: Wire.encode(command)) == command)
        }
        #expect(commands.filter(\.onlyLooks) == [.watch, .scan(Tool.cleanup), .stop, .results(.systemJunk), .activity,
                                                 .checkAccess])
    }

    @Test("Clean-ups across tools add up")
    func reports() {
        var report = CleanReport(tools: [.systemJunk], freed: 10, removedFiles: 2,
                                 skipped: [Skip(path: "/a", reason: "R")])
        report.add(CleanReport(tools: [.trashBins], freed: 5, trashedBytes: 7, removedFiles: 1, trashedItems: 1))
        report.add(CleanReport(tools: [.systemJunk], freed: 1))
        #expect(report.tools == [.systemJunk, .trashBins])
        #expect(report.freed == 16 && report.trashedBytes == 7 && report.removedFiles == 3 && report.trashedItems == 1)
        #expect(report.skipped.count == 1)
        #expect(WorkProgress(tool: .aiClutter, kind: .scanning).tools == [.aiClutter])
    }

    @Test("Settings saved by an older version still read")
    func settings() throws {
        let settings = try JSONDecoder().decode(TidySettings.self, from: Data("{}".utf8))
        #expect(settings == TidySettings())
        var ignored = TidySettings()
        ignored.ignored = ["/Users/pug/Library/Caches/com.x"]
        #expect(ignored.isIgnored("/Users/pug/Library/Caches/com.x"))
        #expect(ignored.isIgnored("/Users/pug/Library/Caches/com.x/y"))
        #expect(!ignored.isIgnored("/Users/pug/Library/Caches/com.xy"))
    }

    @Test("Snapshots and results survive the trip")
    func snapshot() throws {
        let item = ResultItem(id: "user-caches:/a", path: "/a", name: "A", bytes: 10, files: 1, modified: Date(),
                              selected: true, device: 1, inode: 2)
        let runtime = ResultItem(id: "simulator-runtimes:/r.dmg", path: "/r.dmg", name: "iOS 18.1", bytes: 8, files: 1,
                                 modified: nil, selected: false, device: 1, inode: 3,
                                 lastUsed: Date(timeIntervalSince1970: 1_800_000_000))
        let results = ToolResults(tool: .systemJunk, groups: [
            ResultGroup(id: "user-caches", title: "T", description: "D", removal: .delete, needsAdmin: false, items: [item]),
            ResultGroup(id: "simulator-runtimes", title: "T", description: "D", removal: .command, needsAdmin: false,
                        items: [runtime], command: "simctl runtime delete"),
        ])
        let snapshot = HelperSnapshot(version: "1.0", summaries: [results.summary], revision: 3)
        let reply = HelperReply(snapshot: snapshot, results: results, found: [results, ToolResults(tool: .trashBins)])
        let back = try #require(Wire.decode(HelperReply.self, from: Wire.encode(reply)))
        #expect(back.snapshot?.summary(.systemJunk)?.bytes == 18)
        #expect(back.results?.item("user-caches:/a")?.item.name == "A")
        #expect(back.results == results)
        #expect(back.results?.item("simulator-runtimes:/r.dmg")?.group.command == "simctl runtime delete")
        #expect(back.found?.map(\.tool) == [.systemJunk, .trashBins])
        // A reply from a Helper that doesn't know `found` yet still reads.
        let older = try #require(Wire.decode(HelperReply.self, from: Data(#"{"error": "x"}"#.utf8)))
        #expect(older.found == nil && older.error == "x")
        #expect(HelperNames.requirement(identifier: TidyIdentifiers.app).contains("identifier \"com.pugglesoft.TidyPaws\""))
    }
}
