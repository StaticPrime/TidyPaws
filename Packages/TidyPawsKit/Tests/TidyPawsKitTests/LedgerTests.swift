import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Activity and Put Back")
struct LedgerTests {
    @Test("A clean-up cut short still shows; totals count only finished ones")
    func entries() throws {
        let ledger = try Ledger(file: nil)
        let now = Date()
        let cut = try ledger.begin(tool: .systemJunk, planned: ["/a", "/b"], at: now.addingTimeInterval(-60))
        let done = try ledger.begin(tool: .systemJunk, planned: ["/c"], at: now)
        try ledger.finish(done, report: CleanReport(tools: [.systemJunk], freed: 1000, removedFiles: 3,
                                                    skipped: [Skip(path: "/d", reason: "Why")]),
                          trashed: [], at: now)
        let page = try ledger.page(now: now)
        #expect(page.entries.map(\.id) == [done, cut])
        #expect(page.entries[1].finished == nil)
        #expect(page.entries[1].planned == 2)
        #expect(page.entries[0].skipped == [Skip(path: "/d", reason: "Why")])
        #expect(page.totals == ActivityTotals(freed: 1000, freedThisMonth: 1000, inTrash: 0, cleanups: 1))
    }

    @Test("Puts back only what's still in the Trash, and never over anything")
    func putBack() throws {
        let fixture = try Fixture()
        let ledger = try Ledger(file: nil)
        let remover = fixture.remover()
        try fixture.file("Downloads/one.dmg", bytes: 8 * 1024)
        try fixture.file("Downloads/two.dmg")
        try fixture.file("Downloads/three.dmg")
        var outcome = Remover.Outcome()
        for name in ["one", "two", "three"] {
            outcome.add(remover.remove(Remover.Request(path: fixture.path("Downloads/\(name).dmg"), scope: .item,
                                                       removal: .trash)))
        }
        #expect(outcome.trashed.count == 3)
        let entry = try ledger.begin(tool: .systemJunk, planned: outcome.trashed.map(\.original))
        try ledger.finish(entry, report: CleanReport(tools: [.systemJunk], trashedBytes: outcome.trashedBytes,
                                                     trashedItems: 3),
                          trashed: outcome.trashed)
        let trashed = try ledger.page().entries[0].trashed
        #expect(trashed.map { ($0.original as NSString).lastPathComponent } == ["one.dmg", "two.dmg", "three.dmg"])
        #expect(try ledger.page().totals.inTrash == outcome.trashedBytes)

        // Something new took two's place; three was emptied from the Trash and something else has its name there.
        try fixture.file("Downloads/two.dmg")
        try FileManager.default.removeItem(atPath: fixture.trash + "/three.dmg")
        try fixture.file(fixture.trash + "/three.dmg")
        let skipped = try ledger.putBack(trashed.map(\.id))
        #expect(skipped.map(\.reason) == [Ledger.takenReason, Ledger.goneReason])
        #expect(fixture.exists("Downloads/one.dmg"))
        #expect(!fixture.exists(fixture.trash + "/one.dmg"))
        let after = try ledger.page()
        #expect(after.entries[0].trashed.map { $0.putBack != nil } == [true, false, false])
        // Three was emptied from the Trash: what has its name there now isn't it, so it can't be put back.
        #expect(after.entries[0].trashed.map(\.gone) == [false, false, true])
        #expect(after.totals.inTrash == trashed[1].bytes)
        // Put back once only.
        #expect(try ledger.putBack([trashed[0].id]).isEmpty)
    }

    @Test("Kept in a file that outlives the Helper")
    func file() throws {
        let fixture = try Fixture()
        let url = URL(fileURLWithPath: fixture.root + "/Support/TidyPaws.sqlite")
        do {
            let ledger = try Ledger(file: url)
            _ = try ledger.begin(tool: .systemJunk, planned: ["/a"])
        }
        #expect(try Ledger(file: url).page().entries.count == 1)
        #expect(Ledger.file(home: "/Users/pug").path == "/Users/pug/Library/Application Support/TidyPaws/TidyPaws.sqlite")
    }
}
