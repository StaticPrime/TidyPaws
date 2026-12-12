import Foundation
import Testing
@testable import TidyPawsKit

/// A copy that shares nothing with the original: written out byte by byte, as FileManager's copy would be a clone.
func writeCopy(of source: String, to target: String, flippingByteAt flip: Int? = nil) throws {
    var data = try Data(contentsOf: URL(fileURLWithPath: source))
    if let flip { data[flip] ^= 0xFF }
    try FileManager.default.createDirectory(atPath: (target as NSString).deletingLastPathComponent,
                                            withIntermediateDirectories: true)
    try data.write(to: URL(fileURLWithPath: target))
}

@Suite("Duplicates")
struct DuplicatesTests {
    func finder(_ fixture: Fixture, cache: HashCache = HashCache()) -> DuplicateFinder {
        DuplicateFinder(neverTouch: fixture.neverTouch, cache: cache, dates: .none)
    }

    @Test("Only files with exactly the same bytes are copies, and only files that might be are read through")
    func finds() throws {
        let fixture = try Fixture()
        let original = try fixture.file("Documents/report.pdf", bytes: 300_000)
        try writeCopy(of: original, to: fixture.path("Desktop/report copy.pdf"))
        // The same length, and the same first and last 4 KB, but not the same.
        try writeCopy(of: original, to: fixture.path("Documents/draft.pdf"), flippingByteAt: 150_000)
        // The same length, different from the start.
        try writeCopy(of: original, to: fixture.path("Documents/other.pdf"), flippingByteAt: 10)
        try fixture.file("Documents/unique.pdf", bytes: 310_000)
        try fixture.file("Documents/small.txt", bytes: 50_000)
        try writeCopy(of: fixture.path("Documents/small.txt"), to: fixture.path("Documents/small copy.txt"))

        let scan = finder(fixture).scan()
        #expect(scan.roots == [fixture.home])
        #expect(scan.groups.count == 1)
        let group = try #require(scan.groups.first)
        #expect(group.files.map(\.path) == [original, fixture.path("Desktop/report copy.pdf")].sorted())
        #expect(group.size == 300_000)
        #expect(group.id.count == 64)
        // Only the two with the same edges as the original were read through, besides the original.
        #expect(scan.filesRead == 3)
        #expect(group.files.allSatisfy { !$0.freesNothing })
        #expect(DuplicateFinder.verifyIdentical(group.files[0].path, group.files[1].path))
        #expect(!DuplicateFinder.verifyIdentical(original, fixture.path("Documents/draft.pdf")))
        let sent = try JSONDecoder().decode(DuplicatesScan.self, from: JSONEncoder().encode(scan))
        #expect(sent == scan)
    }

    @Test("Hard links are one file, not copies")
    func hardLinks() throws {
        let fixture = try Fixture()
        let original = try fixture.file("Documents/a.bin", bytes: 200_000)
        #expect(link(original, fixture.path("Documents/a-link.bin")) == 0)
        var scan = finder(fixture).scan()
        #expect(scan.groups.isEmpty)
        try writeCopy(of: original, to: fixture.path("Music/b.bin"))
        scan = finder(fixture).scan()
        #expect(scan.groups.count == 1)
        let files = try #require(scan.groups.first?.files)
        #expect(files.count == 2)
        let linked = try #require(files.first { $0.links == 2 })
        #expect(linked.otherLinks.count == 1)
        #expect(linked.freesNothing)
        #expect(DuplicateFinder.reasonToKeep(original, keeping: fixture.path("Documents/a-link.bin"))
            == DuplicateFinder.sameFileReason)
    }

    @Test("Clones share their space, so removing one frees nothing")
    func clones() throws {
        let fixture = try Fixture()
        let original = try fixture.file("Documents/a.bin", bytes: 200_000)
        guard clonefile(original, fixture.path("Documents/a clone.bin"), 0) == 0 else { return }
        let scan = finder(fixture).scan()
        let files = try #require(scan.groups.first?.files)
        #expect(files.count == 2)
        #expect(files[0].cloneID != nil)
        #expect(files[0].cloneID == files[1].cloneID)
        #expect(files.allSatisfy { $0.freesNothing })
        #expect(scan.resultGroups().first?.items.allSatisfy { $0.bytes < 4096 } == true)
    }

    @Test("Never inside packages, Photos libraries, projects kept with Git, or what's protected")
    func skips() throws {
        let fixture = try Fixture()
        let original = try fixture.file("Documents/a.bin", bytes: 200_000)
        for place in ["Applications/Thing.app/Contents/Resources/a.bin", "Pictures/Photos Library.photoslibrary/originals/a.bin",
                      "Projects/repo/.git/objects/a.bin", "Projects/repo/Assets/a.bin", "Library/Keychains/a.bin",
                      "Downloads/Thing.app/Contents/a.bin"] {
            try writeCopy(of: original, to: fixture.path(place))
        }
        #expect(finder(fixture).scan().groups.isEmpty)
    }

    @Test("A SHA-256 worked out once isn't worked out again, even after the cache is kept and read back")
    func cache() throws {
        let fixture = try Fixture()
        let original = try fixture.file("Documents/a.bin", bytes: 200_000)
        try writeCopy(of: original, to: fixture.path("Music/b.bin"))
        let cache = HashCache()
        #expect(finder(fixture, cache: cache).scan().filesRead == 2)
        #expect(cache.count == 2)
        #expect(finder(fixture, cache: cache).scan().filesRead == 0)

        let saved = try JSONEncoder().encode(cache.snapshot())
        let restored = HashCache(snapshot: try JSONDecoder().decode(HashCache.Snapshot.self, from: saved))
        let scan = finder(fixture, cache: restored).scan()
        #expect(scan.filesRead == 0)
        #expect(scan.groups.count == 1)

        // A file that changed is read again.
        try fixture.age(fixture.path("Music/b.bin"), 60)
        #expect(finder(fixture, cache: restored).scan().filesRead == 1)
    }

    @Test("The cache forgets what was used longest ago once it's full")
    func cacheLimit() {
        let cache = HashCache(limit: 4)
        func key(_ inode: UInt64) -> HashCache.Key { HashCache.Key(device: 1, inode: inode, size: 1, modified: 1) }
        for inode in 1...4 { cache.store(Data([UInt8(inode)]), for: key(UInt64(inode))) }
        _ = cache.digest(for: key(1))
        cache.store(Data([5]), for: key(5))
        #expect(cache.count == 3)
        #expect(cache.digest(for: key(1)) == Data([1]))
        #expect(cache.digest(for: key(2)) == nil)
    }

    @Test("Just before a copy goes, it's checked byte for byte against the one that stays")
    func checkBeforeRemoving() throws {
        let fixture = try Fixture()
        let kept = try fixture.file("Documents/a.bin", bytes: 200_000)
        let copy = fixture.path("Desktop/a.bin")
        try writeCopy(of: kept, to: copy)
        #expect(DuplicateFinder.reasonToKeep(copy, keeping: kept) == nil)
        try writeCopy(of: kept, to: copy, flippingByteAt: 100_000)
        #expect(DuplicateFinder.reasonToKeep(copy, keeping: kept) == DuplicateFinder.differentReason)
        #expect(DuplicateFinder.reasonToKeep(copy, keeping: fixture.path("gone")) == DuplicateFinder.keptGoneReason)
        #expect(DuplicateFinder.reasonToKeep(fixture.path("gone"), keeping: kept) == Remover.goneReason)
    }
}

@Suite("Smart Select")
struct SmartSelectTests {
    static let now = Date()

    func file(_ path: String, added: TimeInterval = 0, modified: TimeInterval = 0) -> DuplicateFile {
        DuplicateFile(path: path, size: 1000, allocated: 4096, privateSize: 4096, cloneID: nil, created: nil,
                      modified: Self.now.addingTimeInterval(-modified), added: Self.now.addingTimeInterval(-added),
                      device: 1, inode: UInt64(truncatingIfNeeded: path.hashValue))
    }

    func keeper(_ paths: [DuplicateFile], _ select: SmartSelect = SmartSelect(home: "/Users/me", temporaryFolders: ["/tmp-x"]),
                strategy: SmartSelect.Strategy = .smart) -> String? {
        select.keeper(of: DuplicateGroup(id: "x", size: 1000, files: paths), strategy: strategy)?.path
    }

    @Test("Each rule in turn decides, when the ones before it can't")
    func rules() {
        // A preferred folder beats everything after it.
        let preferring = SmartSelect(home: "/Users/me", temporaryFolders: [], preferredFolders: ["/Users/me/Archive/Keep"])
        #expect(keeper([file("/Users/me/a.pdf"), file("/Users/me/Archive/Keep/deep/er/a copy.pdf")], preferring)
            == "/Users/me/Archive/Keep/deep/er/a copy.pdf")
        // Then anywhere but Downloads, the Desktop or a temporary folder.
        #expect(keeper([file("/Users/me/Downloads/a.pdf"), file("/Users/me/Documents/Work/2024/a copy.pdf")])
            == "/Users/me/Documents/Work/2024/a copy.pdf")
        #expect(keeper([file("/tmp-x/a.pdf"), file("/Users/me/Documents/Work/a.pdf")]) == "/Users/me/Documents/Work/a.pdf")
        // Then a name without a copy's marks.
        #expect(keeper([file("/Users/me/a (1).pdf"), file("/Users/me/Documents/Work/a.pdf")]) == "/Users/me/Documents/Work/a.pdf")
        // Then the shortest path.
        #expect(keeper([file("/Users/me/Documents/Work/a.pdf"), file("/Users/me/Music/a.pdf")]) == "/Users/me/Music/a.pdf")
        // Then the one that arrived first.
        #expect(keeper([file("/Users/me/Music/a.pdf", added: 10), file("/Users/me/Books/a.pdf", added: 100)])
            == "/Users/me/Books/a.pdf")
    }

    @Test("Keeping the newest or the oldest instead")
    func newestAndOldest() {
        let files = [file("/Users/me/Documents/a.pdf", modified: 100), file("/Users/me/Downloads/a (1).pdf", modified: 10)]
        #expect(keeper(files, strategy: .newest) == "/Users/me/Downloads/a (1).pdf")
        #expect(keeper(files, strategy: .oldest) == "/Users/me/Documents/a.pdf")
        #expect(keeper(files) == "/Users/me/Documents/a.pdf")
    }

    @Test("What Finder and browsers add to a copy's name")
    func copyMarks() {
        for name in ["Report copy.pdf", "Report copy 2.pdf", "Report (1).pdf", "Report(12).pdf", "Report 2.pdf",
                     "Report - Copy.docx", "REPORT COPY.PDF"] {
            #expect(SmartSelect.hasCopyMark(name), "\(name)")
        }
        for name in ["Report.pdf", "2 Reports.pdf", "Report2.pdf", "Copyright.txt", "(1).pdf", "Report 2024.pdf",
                     "Notes (draft).txt"] {
            #expect(!SmartSelect.hasCopyMark(name), "\(name)")
        }
    }

    @Test("Never every copy: one always stays, however the selection was made")
    func neverAll() {
        let select = SmartSelect(home: "/Users/me")
        let group = DuplicateGroup(id: "x", size: 1000, files: [file("/Users/me/a.pdf"), file("/Users/me/b/a.pdf"),
                                                                 file("/Users/me/c/a.pdf")])
        let chosen = select.selection(in: group)
        #expect(chosen.count == 2)
        #expect(!chosen.contains("/Users/me/a.pdf"))
        #expect(group.keepsACopy(removing: Set(chosen)))
        #expect(group.trashRequests(removing: Set(chosen)).count == 2)
        #expect(group.trashRequests(removing: Set(chosen)).allSatisfy { $0.removal == .trash && $0.scope == .item })

        let everything = Set(group.files.map(\.path))
        #expect(!group.keepsACopy(removing: everything))
        #expect(group.trashRequests(removing: everything).isEmpty)
        let scan = DuplicatesScan(roots: ["/Users/me"], minimumSize: 1, scannedAt: Self.now, groups: [group])
        let review = scan.resultGroups(selecting: everything, keeping: select)
        #expect(review.first?.items.filter(\.selected).count == 2)
        #expect(review.first?.items.first { !$0.selected }?.path == "/Users/me/a.pdf")
        #expect(scan.resultGroups().first?.items.allSatisfy { !$0.selected } == true)
        #expect(review.first?.removal == .trash)
        #expect(select.selection(in: DuplicateGroup(id: "y", size: 1, files: [file("/Users/me/only.pdf")])).isEmpty)
    }
}
