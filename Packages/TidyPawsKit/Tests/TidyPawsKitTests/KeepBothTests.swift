import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Keep Both, Free the Space")
struct KeepBothTests {
    /// Two separate files with the same bytes, on this Mac's APFS temporary folder; nil where it isn't APFS.
    func pair(_ fixture: Fixture) throws -> (kept: String, duplicate: String)? {
        let kept = try fixture.file("Documents/kept.mov", bytes: 600_000)
        let duplicate = fixture.path("Desktop/duplicate.mov")
        try writeCopy(of: kept, to: duplicate)
        guard KeepBoth.isAPFS(fixture.home) else { return nil }
        return (kept, duplicate)
    }

    func leftovers(_ fixture: Fixture, _ folder: String) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: fixture.path(folder)).filter { $0.contains("tidypaws-") }
    }

    @Test("The duplicate becomes a clone with the same bytes and all its own details, and its space is freed")
    func replaces() throws {
        let fixture = try Fixture()
        guard let (kept, duplicate) = try pair(fixture) else { return }
        // The duplicate's own details: tags, quarantine, a comment, permissions and dates.
        let tags = try PropertyListSerialization.data(fromPropertyList: ["Red\n6", "Work"], format: .binary, options: 0)
        #expect(ExtendedAttributes.set("com.apple.metadata:_kMDItemUserTags", tags, on: duplicate))
        #expect(ExtendedAttributes.set("com.apple.quarantine", Data("0083;5f3a1b2c;Safari;".utf8), on: duplicate))
        #expect(ExtendedAttributes.set("org.example.note", Data("mine".utf8), on: duplicate))
        #expect(ExtendedAttributes.set("org.example.kept-only", Data("theirs".utf8), on: kept))
        #expect(chmod(duplicate, 0o640) == 0)
        let made = Date(timeIntervalSince1970: 1_500_000_000)
        let changed = Date(timeIntervalSince1970: 1_600_000_000)
        try FileManager.default.setAttributes([.creationDate: made, .modificationDate: changed], ofItemAtPath: duplicate)
        // Finder's Date Added, where the disk lets it be set.
        let arrived = Date(timeIntervalSince1970: 1_550_000_000)
        let addedBefore = KeepBoth.setAddedTime(of: duplicate, arrived) ? FileStatus.addedTime(duplicate) : nil
        if let addedBefore { #expect(abs(addedBefore.timeIntervalSince(arrived)) < 1) }
        let before = try #require(FileStatus.of(duplicate))
        let attributesBefore = try #require(ExtendedAttributes.names(duplicate)).sorted()
        let keptBefore = try #require(FileStatus.of(kept))

        let outcome = KeepBoth(neverTouch: fixture.neverTouch).replace(duplicate, withCloneOf: kept)
        guard case .freed(let freed) = outcome else {
            Issue.record("Refused: \(outcome)")
            return
        }
        #expect(freed >= 600_000)
        let after = try #require(FileStatus.of(duplicate))
        #expect(after.inode != before.inode)
        #expect(DuplicateFinder.verifyIdentical(duplicate, kept))
        #expect(after.mode & 0o7777 == 0o640)
        #expect(after.modified.tv_sec == before.modified.tv_sec && after.modified.tv_nsec == before.modified.tv_nsec)
        #expect(after.created.tv_sec == before.created.tv_sec)
        #expect(after.owner == before.owner && after.group == before.group)
        #expect(try #require(ExtendedAttributes.names(duplicate)).sorted() == attributesBefore)
        #expect(ExtendedAttributes.value("com.apple.metadata:_kMDItemUserTags", of: duplicate) == tags)
        #expect(ExtendedAttributes.value("org.example.kept-only", of: duplicate) == nil)
        if let addedBefore, let addedAfter = FileStatus.addedTime(duplicate) {
            #expect(abs(addedAfter.timeIntervalSince(addedBefore)) < 1)
        }
        // The kept file is as it was, and the two now share their blocks.
        let keptAfter = try #require(FileStatus.of(kept))
        #expect(keptAfter.inode == keptBefore.inode)
        #expect(ExtendedAttributes.value("org.example.kept-only", of: kept) == Data("theirs".utf8))
        if let one = CloneInfo.of(duplicate), let other = CloneInfo.of(kept) {
            #expect(one.cloneID == other.cloneID)
            #expect(one.privateSize < 16 * 1024)
        }
        #expect(try leftovers(fixture, "Desktop").isEmpty)

        // Done twice, there's nothing more to free.
        guard case .refused(let skip) = KeepBoth(neverTouch: fixture.neverTouch).replace(duplicate, withCloneOf: kept) else {
            Issue.record("Cloned twice")
            return
        }
        #expect(skip.reason == KeepBoth.alreadyReason)
    }

    @Test("Its ACL comes with it")
    func acl() throws {
        let fixture = try Fixture()
        guard let (kept, duplicate) = try pair(fixture) else { return }
        let rule = try #require(acl_from_text("!#acl 1\ngroup:ABCDEFAB-CDEF-ABCD-EFAB-CDEF0000000C:everyone:12:deny:write\n"))
        defer { acl_free(UnsafeMutableRawPointer(rule)) }
        #expect(acl_set_link_np(duplicate, ACL_TYPE_EXTENDED, rule) == 0)
        let outcome = KeepBoth(neverTouch: fixture.neverTouch).replace(duplicate, withCloneOf: kept)
        guard case .freed = outcome else {
            Issue.record("Refused: \(outcome)")
            return
        }
        let copied = try #require(acl_get_link_np(duplicate, ACL_TYPE_EXTENDED))
        defer { acl_free(UnsafeMutableRawPointer(copied)) }
        var length = 0
        let text = try #require(acl_to_text(copied, &length))
        defer { acl_free(UnsafeMutableRawPointer(text)) }
        #expect(String(cString: text).contains("deny:write"))
        #expect(acl_get_link_np(kept, ACL_TYPE_EXTENDED) == nil)
    }

    @Test("Files that aren't the same are left as they were")
    func different() throws {
        let fixture = try Fixture()
        guard let (kept, duplicate) = try pair(fixture) else { return }
        try writeCopy(of: kept, to: duplicate, flippingByteAt: 300_000)
        let before = try #require(FileStatus.of(duplicate))
        let outcome = KeepBoth(neverTouch: fixture.neverTouch).replace(duplicate, withCloneOf: kept)
        #expect(outcome == .refused(Skip(path: duplicate, reason: DuplicateFinder.differentReason)))
        #expect(FileStatus.of(duplicate)?.inode == before.inode)
        #expect(try leftovers(fixture, "Desktop").isEmpty)
    }

    @Test("Hard links, protected places, cloud folders and the same file twice are turned away")
    func refuses() throws {
        let fixture = try Fixture()
        guard let (kept, duplicate) = try pair(fixture) else { return }
        let keepBoth = KeepBoth(neverTouch: fixture.neverTouch)
        func reason(_ outcome: KeepBoth.Outcome) -> String? {
            if case .refused(let skip) = outcome { return skip.reason }
            return nil
        }

        #expect(link(duplicate, fixture.path("Desktop/linked.mov")) == 0)
        #expect(reason(keepBoth.replace(duplicate, withCloneOf: kept)) == KeepBoth.linkedReason)
        unlink(fixture.path("Desktop/linked.mov"))

        #expect(reason(keepBoth.replace(duplicate, withCloneOf: duplicate)) == KeepBoth.sameFileReason)

        let secret = fixture.path("Library/Keychains/kept.mov")
        try writeCopy(of: kept, to: secret)
        #expect(reason(keepBoth.replace(secret, withCloneOf: kept)) == NeverTouch.secretsReason)

        let cloud = fixture.path("Library/Mobile Documents/com~apple~CloudDocs/kept.mov")
        try writeCopy(of: kept, to: cloud)
        #expect(reason(keepBoth.replace(cloud, withCloneOf: kept)) == KeepBoth.cloudReason)

        symlink(kept, fixture.path("Desktop/alias.mov"))
        #expect(reason(keepBoth.replace(fixture.path("Desktop/alias.mov"), withCloneOf: kept)) == Remover.linkReason)

        #expect(reason(keepBoth.replace(fixture.path("Desktop/gone.mov"), withCloneOf: kept)) == Remover.goneReason)

        // A different length is turned away before anything is read.
        try fixture.file("Desktop/shorter.mov", bytes: 1000)
        #expect(reason(keepBoth.replace(fixture.path("Desktop/shorter.mov"), withCloneOf: kept))
            == DuplicateFinder.differentReason)
        #expect(try leftovers(fixture, "Desktop").isEmpty)
    }
}
