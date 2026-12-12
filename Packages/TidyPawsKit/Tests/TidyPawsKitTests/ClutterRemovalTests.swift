import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Removing Clutter, and Space Map's walk once things go")
struct ClutterRemovalTests {
    func removal(_ fixture: Fixture) -> ClutterRemoval {
        ClutterRemoval(remover: fixture.remover(), keepBoth: KeepBoth(neverTouch: fixture.neverTouch))
    }

    func duplicates(_ fixture: Fixture) -> ToolResults {
        let scan = DuplicateFinder(neverTouch: fixture.neverTouch, dates: .none).scan()
        return ToolResults(tool: .duplicates, scannedAt: scan.scannedAt,
                           groups: scan.resultGroups(keeping: SmartSelect(home: fixture.home)))
    }

    @Test("Big files go to the Trash whole, and each is recorded in Activity")
    func largeFiles() throws {
        let fixture = try Fixture()
        let movie = try fixture.file("Movies/holiday.mov", bytes: 2_000_000)
        try fixture.file("Movies/trailer.mov", bytes: 1_500_000)
        let scan = LargeFilesScanner(neverTouch: fixture.neverTouch, minimumSize: Clutter.megabyte, dates: .none).scan()
        let found = ToolResults(tool: .largeFiles, scannedAt: scan.scannedAt, groups: scan.resultGroups())
        let chosen = try #require(found.groups.flatMap(\.items).first { $0.path == movie })
        let ledger = try Ledger(file: nil)
        let report = try removal(fixture).remove(found, chosen: [chosen.id, "nothing-like-it"], ledger: ledger)
        #expect(report.trashedItems == 1)
        #expect(!fixture.exists("Movies/holiday.mov"))
        #expect(fixture.exists("Movies/trailer.mov"))
        #expect(report.skipped.map(\.path) == ["nothing-like-it"])
        let entry = try #require(try ledger.page().entries.first)
        #expect(entry.tool == .largeFiles)
        #expect(entry.trashed.map(\.original) == [movie])
    }

    @Test("Smart Select's copy comes first, a copy goes only while one stays, and never if they differ now")
    func copies() throws {
        let fixture = try Fixture()
        let kept = try fixture.file("Documents/report.pdf", bytes: 300_000)
        let download = fixture.path("Downloads/report.pdf")
        let desktop = fixture.path("Desktop/report copy.pdf")
        try writeCopy(of: kept, to: download)
        try writeCopy(of: kept, to: desktop)
        let found = duplicates(fixture)
        let group = try #require(found.groups.first)
        #expect(group.items.first?.path == kept)
        #expect(group.items.allSatisfy { !$0.selected })
        let ids = Dictionary(uniqueKeysWithValues: group.items.map { ($0.path, $0.id) })

        // Every copy chosen: none goes.
        var report = try removal(fixture).remove(found, chosen: Array(ids.values), ledger: nil)
        #expect(report.trashedItems == 0)
        #expect(report.skipped.count == 3)
        #expect(report.skipped.allSatisfy { $0.reason == ClutterRemoval.everyCopyReason })

        // The copy that stays changed since: what's chosen stays too.
        let original = try Data(contentsOf: URL(fileURLWithPath: kept))
        try writeCopy(of: kept, to: kept, flippingByteAt: 1000)
        report = try removal(fixture).remove(found, chosen: [ids[download]!], ledger: nil)
        #expect(report.trashedItems == 0)
        #expect(report.skipped.first?.reason == DuplicateFinder.differentReason)
        try original.write(to: URL(fileURLWithPath: kept))

        report = try removal(fixture).remove(found, chosen: [ids[download]!, ids[desktop]!], ledger: nil)
        #expect(report.trashedItems == 2)
        #expect(Walker.Item.at(kept) != nil)
        #expect(Walker.Item.at(download) == nil)
        #expect(Walker.Item.at(desktop) == nil)
    }

    @Test("Keep Both, Free the Space leaves every copy where it was and moves nothing to the Trash")
    func sharing() throws {
        let fixture = try Fixture()
        let kept = try fixture.file("Documents/photo.raw", bytes: 400_000)
        let copy = fixture.path("Downloads/photo.raw")
        try writeCopy(of: kept, to: copy)
        let found = duplicates(fixture)
        let item = try #require(found.groups.first?.items.first { $0.path == copy })
        let ledger = try Ledger(file: nil)
        let report = try removal(fixture).remove(found, chosen: [item.id], sharingSpace: true, ledger: ledger)
        #expect(report.skipped.isEmpty)
        #expect(report.trashedItems == 0)
        #expect(report.freed > 0)
        #expect(DuplicateFinder.verifyIdentical(kept, copy))
        let clones = (try #require(CloneInfo.of(kept)), try #require(CloneInfo.of(copy)))
        #expect(clones.0.cloneID == clones.1.cloneID)
        #expect(try ledger.page().entries.first?.freed == report.freed)
    }

    @Test("What goes to the Trash comes out of the map, and out of every folder it was in")
    func spaceMap() throws {
        let fixture = try Fixture()
        try fixture.file("Projects/a/one.bin", bytes: 200_000)
        try fixture.file("Projects/a/two.bin", bytes: 100_000)
        try fixture.file("Projects/b/three.bin", bytes: 50_000)
        let top = fixture.path("Projects")
        var tree = SpaceWalker(neverTouch: fixture.neverTouch).sizeTree(of: top)
        let before = tree.bytes
        let folder = try #require(tree.entry(at: top + "/a"))
        let removed = tree.remove(top + "/a"), again = tree.remove(top + "/a"), whole = tree.remove(top)
        #expect(removed)
        #expect(!again)
        #expect(!whole)
        #expect(tree.bytes == before - folder.bytes)
        #expect(tree.items == 1)
        #expect(tree.entry(at: top + "/a") == nil)
        #expect(tree.level(top)?.children.map(\.name) == ["b"])
        #expect(tree.level(top)?.entry.bytes == tree.bytes)
        let summary = tree.summary(name: "Projects", walkedAt: Date(), volume: nil)
        #expect(summary.bytes == tree.bytes)
        #expect(summary.systemData == 0)
    }

    @Test("Settings and choices from before Clutter still read")
    func olderWire() throws {
        let settings = try JSONDecoder().decode(TidySettings.self, from: Data(#"{"ignored":["/x"]}"#.utf8))
        #expect(settings.clutterFolder == nil)
        #expect(settings.largeFileMinimum == LargeFilesScanner.defaultMinimumSize)
        #expect(settings.duplicateMinimum == DuplicateFinder.defaultMinimumSize)
        let choice = try JSONDecoder().decode(CleanChoice.self, from: Data(#"{"tool":"duplicates","items":["a"]}"#.utf8))
        #expect(choice == CleanChoice(tool: .duplicates, items: ["a"]))
        #expect(!HelperCommand.trashFromSpaceMap(["/a"]).onlyLooks)
        #expect(HelperCommand.mapSpace("/").onlyLooks)
        #expect(!HelperCommand.removeCloudDownloads(["/a"]).onlyLooks)
    }

    @Test("What two tools both found, or what's inside a folder also offered, counts and goes once")
    func countedOnce() {
        func item(_ path: String, _ bytes: Int64) -> ResultItem {
            ResultItem(id: path, path: path, name: (path as NSString).lastPathComponent, bytes: bytes, files: 1,
                       modified: nil, selected: false, device: 1, inode: 1)
        }
        let iso = item("/Users/a/Downloads/Windows.iso", 6_000)
        let folder = item("/Users/a/Downloads/Old", 500)
        let inside = item("/Users/a/Downloads/Old/movie.mov", 400)
        let alike = item("/Users/a/Downloads/Older/x.mov", 70)
        #expect(ResultItem.bytesTogether([iso, folder, iso, inside, alike]) == 6_570)
        #expect(ResultItem.outermost([iso, folder, iso, inside, alike], path: \.path).map(\.path)
                == [iso.path, folder.path, alike.path])
        let pairs: [(Tool, ResultItem)] = [(.largeFiles, iso), (.downloads, iso), (.downloads, inside)]
        #expect(ResultItem.outermost(pairs, path: \.1.path).map(\.0) == [.largeFiles, .downloads])
        #expect(ResultItem.bytesTogether([]) == 0)
    }
}
