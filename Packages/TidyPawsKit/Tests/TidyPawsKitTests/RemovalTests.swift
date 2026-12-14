import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Removing, with every check again")
struct RemovalTests {
    func request(_ fixture: Fixture, _ relative: String, scope: Rule.Scope = .contents, removal: Rule.Removal = .delete,
                 cutoff: Date? = nil, modified: Date? = nil) -> Remover.Request {
        let item = Walker.Item.at(fixture.path(relative))
        return Remover.Request(path: fixture.path(relative), scope: scope, removal: removal, cutoff: cutoff,
                               modified: modified, device: item?.device, inode: item?.inode)
    }

    @Test("Emptying a folder keeps the folder, and frees about what was there")
    func contents() throws {
        let fixture = try Fixture()
        try fixture.file("Library/Caches/com.x/a", bytes: 32 * 1024)
        try fixture.file("Library/Caches/com.x/deep/er/b", bytes: 32 * 1024)
        let outcome = fixture.remover().remove(request(fixture, "Library/Caches/com.x"))
        #expect(outcome.skipped.isEmpty)
        #expect(outcome.removedFiles == 2)
        #expect(outcome.freed >= 64 * 1024)
        #expect(fixture.exists("Library/Caches/com.x"))
        #expect(!fixture.exists("Library/Caches/com.x/a"))
        #expect(!fixture.exists("Library/Caches/com.x/deep"))
    }

    @Test("Taking something whole")
    func whole() throws {
        let fixture = try Fixture()
        try fixture.file("Library/Logs/DiagnosticReports/Retired/old.ips", age: 40 * Fixture.day)
        let outcome = fixture.remover().remove(request(fixture, "Library/Logs/DiagnosticReports/Retired", scope: .item))
        #expect(outcome.removedFiles == 1)
        #expect(!fixture.exists("Library/Logs/DiagnosticReports/Retired"))
        #expect(fixture.exists("Library/Logs/DiagnosticReports"))
    }

    @Test("Only what's older than the rule allows; folders still holding something stay")
    func cutoff() throws {
        let fixture = try Fixture()
        try fixture.file("Library/Logs/App/old.log", age: 40 * Fixture.day)
        try fixture.file("Library/Logs/App/new.log")
        try fixture.file("Library/Logs/App/Old/older.log", age: 50 * Fixture.day)
        try fixture.file("Library/Logs/App/Mixed/old.log", age: 50 * Fixture.day)
        try fixture.file("Library/Logs/App/Mixed/new.log")
        let outcome = fixture.remover().remove(request(fixture, "Library/Logs/App",
                                                       cutoff: Date().addingTimeInterval(-30 * Fixture.day)))
        #expect(outcome.removedFiles == 3)
        #expect(fixture.exists("Library/Logs/App/new.log"))
        #expect(fixture.exists("Library/Logs/App/Mixed/new.log"))
        #expect(!fixture.exists("Library/Logs/App/Old"))
        #expect(!fixture.exists("Library/Logs/App/old.log"))
    }

    @Test("Something else in its place since the scan is left alone")
    func replaced() throws {
        let fixture = try Fixture()
        try fixture.file("Library/Caches/com.x/a")
        let scanned = request(fixture, "Library/Caches/com.x")
        try FileManager.default.removeItem(atPath: fixture.path("Library/Caches/com.x"))
        try fixture.file("Library/Caches/com.x/precious")
        let outcome = fixture.remover().remove(scanned)
        #expect(outcome.skipped.map(\.reason) == [Remover.changedReason])
        #expect(fixture.exists("Library/Caches/com.x/precious"))
    }

    @Test("A link in its place is never followed")
    func linkInstead() throws {
        let fixture = try Fixture()
        try fixture.file("Documents/precious")
        symlink(fixture.path("Documents"), fixture.path("Library/Caches/com.x"))
        let outcome = fixture.remover().remove(request(fixture, "Library/Caches/com.x"))
        #expect(outcome.skipped.map(\.reason) == [Remover.linkReason])
        #expect(fixture.exists("Documents/precious"))
    }

    @Test("A link inside goes, and what it points to stays")
    func linkInside() throws {
        let fixture = try Fixture()
        try fixture.file("Documents/precious")
        try fixture.file("Library/Caches/com.x/a")
        symlink(fixture.path("Documents"), fixture.path("Library/Caches/com.x/to-documents"))
        let outcome = fixture.remover().remove(request(fixture, "Library/Caches/com.x"))
        #expect(outcome.skipped.isEmpty)
        #expect(!fixture.exists("Library/Caches/com.x/to-documents"))
        #expect(fixture.exists("Documents/precious"))
    }

    @Test("A folder swapped for a link partway through takes nothing from where the link points")
    func swappedForLink() throws {
        let fixture = try Fixture()
        try fixture.file("Documents/precious")
        try fixture.file("Library/Caches/com.x/sub/precious")
        let sub = fixture.path("Library/Caches/com.x/sub")
        var visits = 0
        // As the file inside is reached (the top, then sub, then it), sub becomes a link to Documents, as someone
        // racing a clean-up run as root might make it.
        let outcome = fixture.remover().remove(request(fixture, "Library/Caches/com.x"), shouldStop: {
            visits += 1
            if visits == 3 {
                rename(sub, sub + "-moved")
                symlink(fixture.path("Documents"), sub)
            }
            return false
        })
        #expect(visits >= 3)
        #expect(fixture.exists("Documents/precious"))
        #expect(!fixture.exists("Library/Caches/com.x/sub-moved/precious"))
        #expect(outcome.removedFiles == 1)
    }

    @Test("Locked files stay, and say so")
    func locked() throws {
        let fixture = try Fixture()
        let file = try fixture.file("Library/Caches/com.x/locked")
        try fixture.file("Library/Caches/com.x/free")
        #expect(chflags(file, UInt32(UF_IMMUTABLE)) == 0)
        let outcome = fixture.remover().remove(request(fixture, "Library/Caches/com.x"))
        #expect(fixture.exists("Library/Caches/com.x/locked"))
        #expect(!fixture.exists("Library/Caches/com.x/free"))
        #expect(outcome.skipped.map(\.reason) == ["1 locked item stayed."])
    }

    @Test("The never-touch list, whatever the request")
    func neverTouch() throws {
        let fixture = try Fixture()
        try fixture.file(".ssh/id_ed25519")
        try fixture.file("Library/Caches/com.x/a")
        let remover = fixture.remover()
        for path in [".ssh", "Library/Caches", "Library", ""] {
            let outcome = remover.remove(request(fixture, path, scope: .item))
            #expect(outcome.skipped.count == 1, "\(path)")
            #expect(outcome.removedFiles == 0)
        }
        #expect(fixture.exists(".ssh/id_ed25519"))
        #expect(fixture.exists("Library/Caches/com.x/a"))
        let relative = remover.remove(Remover.Request(path: "Library/Caches/com.x", scope: .item, removal: .delete))
        #expect(relative.skipped.map(\.reason) == [NeverTouch.pathReason])
    }

    @Test("To the Trash, unless it changed since the scan")
    func trash() throws {
        let fixture = try Fixture()
        try fixture.file("Downloads/old.dmg", bytes: 16 * 1024, age: 10 * Fixture.day)
        let scanned = Date().addingTimeInterval(-10 * Fixture.day)
        let outcome = fixture.remover().remove(request(fixture, "Downloads/old.dmg", scope: .item, removal: .trash,
                                                       modified: scanned))
        #expect(outcome.skipped.isEmpty)
        #expect(outcome.trashed.map(\.location) == [fixture.trash + "/old.dmg"])
        #expect(outcome.trashedBytes >= 16 * 1024)
        #expect(!fixture.exists("Downloads/old.dmg"))

        try fixture.file("Downloads/changed.dmg", age: 10 * Fixture.day)
        let stale = request(fixture, "Downloads/changed.dmg", scope: .item, removal: .trash, modified: scanned)
        try fixture.age(fixture.path("Downloads/changed.dmg"), 0)
        #expect(fixture.remover().remove(stale).skipped.map(\.reason) == [Remover.changedReason])
        #expect(fixture.exists("Downloads/changed.dmg"))

        try fixture.file("Downloads/folder/x")
        let contents = request(fixture, "Downloads/folder", scope: .contents, removal: .trash)
        #expect(fixture.remover().remove(contents).skipped.map(\.reason) == [Remover.wholeReason])
    }
}
