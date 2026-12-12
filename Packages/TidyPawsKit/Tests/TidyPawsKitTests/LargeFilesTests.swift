import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Large & Old Files")
struct LargeFilesTests {
    static let big = 1_500_000

    func scanner(_ fixture: Fixture, dates: FileDates = .none,
                 isIgnored: @escaping @Sendable (String) -> Bool = { _ in false }) -> LargeFilesScanner {
        LargeFilesScanner(neverTouch: fixture.neverTouch, minimumSize: Clutter.megabyte, dates: dates, isIgnored: isIgnored)
    }

    @Test("Big files are found; small ones, Git's insides, protected places and ignored folders aren't")
    func finds() throws {
        let fixture = try Fixture()
        try fixture.file("Movies/film.mov", bytes: Self.big)
        try fixture.file("Documents/small.pdf", bytes: 100_000)
        try fixture.file("Projects/repo/.git/objects/pack/pack-1.pack", bytes: Self.big)
        try fixture.file("Library/Keychains/login.keychain-db", bytes: Self.big)
        try fixture.file("Ignored/huge.zip", bytes: Self.big)
        let ignored = fixture.path("Ignored")
        let scan = scanner(fixture, isIgnored: { $0 == ignored }).scan()
        #expect(scan.root == fixture.home)
        #expect(scan.items.map(\.name) == ["film.mov"])
        let film = try #require(scan.items.first)
        #expect(film.kind == .video)
        #expect(!film.isPackage)
        #expect(film.allocated >= Int64(Self.big))
        #expect(film.frees >= Int64(Self.big))
        #expect(film.created != nil)
        #expect(!scan.isPartial)
    }

    @Test("A package is one item, measured whole, and never picked apart")
    func packages() throws {
        let fixture = try Fixture()
        try fixture.file("Downloads/Big.app/Contents/MacOS/Big", bytes: 800_000)
        try fixture.file("Downloads/Big.app/Contents/Resources/data", bytes: 800_000)
        try fixture.file("Downloads/Big.app/Contents/Resources/huge.mov", bytes: Self.big)
        try fixture.file("Downloads/Tiny.app/Contents/MacOS/Tiny", bytes: 10_000)
        let scan = scanner(fixture).scan()
        #expect(scan.items.count == 1)
        let app = try #require(scan.items.first)
        #expect(app.name == "Big.app")
        #expect(app.isPackage)
        #expect(app.files == 3)
        #expect(app.allocated >= 3_100_000)
        #expect(app.kind == .other)
        #expect(Clutter.isPackage(fixture.path("Pictures/Photos Library.photoslibrary")))
        #expect(!Clutter.isPackage(fixture.path("Library/Containers/com.example.app.helper")))
        #expect(!Clutter.isPackage(fixture.path("Documents/Plain folder")))
    }

    @Test("Only the person's own files: never apps' data in Library, apps, what's hidden, or a Photos library")
    func leftOut() throws {
        let fixture = try Fixture()
        try fixture.file("Movies/film.mov", bytes: Self.big)
        try fixture.file("Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw", bytes: Self.big)
        try fixture.file("Library/Application Support/Game/assets.pak", bytes: Self.big)
        try fixture.file(".ollama/models/blobs/sha256-1", bytes: Self.big)
        try fixture.file("Applications/Big.app/Contents/MacOS/Big", bytes: Self.big)
        try fixture.file("Movies/.hidden.mov", bytes: Self.big)
        try fixture.file("Pictures/Photos Library.photoslibrary/originals/a.heic", bytes: Self.big)
        let scan = scanner(fixture).scan()
        #expect(scan.items.map(\.name) == ["film.mov"])

        let home = fixture.home
        #expect(Clutter.leavesOut(home + "/Library", home: home))
        #expect(Clutter.leavesOut(home + "/Applications", home: home))
        #expect(Clutter.leavesOut(home + "/.docker", home: home))
        #expect(Clutter.leavesOut("/Users/someone/Library", home: home))
        #expect(Clutter.leavesOut("/Volumes/Backup/Library", home: home))
        #expect(Clutter.leavesOut("/System", home: home))
        #expect(!Clutter.leavesOut("/Users", home: home))
        #expect(!Clutter.leavesOut(home + "/Documents/Library", home: home))
        #expect(!Clutter.leavesOut(home + "/Movies", home: home))
        #expect(Clutter.isLeftOut(home + "/Library/Containers/com.docker.docker", home: home))
        #expect(Clutter.isLeftOut(home + "/.ollama/models", home: home))
        #expect(!Clutter.isLeftOut(home + "/Documents/Projects", home: home))
        #expect(!Clutter.isLeftOut(home, home: home))
        #expect(fixture.neverTouch.reason(for: home + "/Pictures/Photos Library.photoslibrary") == NeverTouch.libraryReason)
        #expect(fixture.neverTouch.reason(for: home + "/Library/Containers/com.docker.docker/Data/vms/0/data/Docker.raw")
                == NeverTouch.dockerReason)
    }

    @Test("A file with hard links is listed once, and removing one of its names frees nothing")
    func hardLinks() throws {
        let fixture = try Fixture()
        let first = try fixture.file("Archives/a.zip", bytes: Self.big)
        #expect(link(first, fixture.path("Archives/b.zip")) == 0)
        let scan = scanner(fixture).scan()
        #expect(scan.items.count == 1)
        #expect(scan.items.first?.links == 2)
        #expect(scan.items.first?.frees == 0)
    }

    @Test("A clone frees next to nothing")
    func clones() throws {
        let fixture = try Fixture()
        let original = try fixture.file("Disk Images/original.dmg", bytes: Self.big)
        guard clonefile(original, fixture.path("Disk Images/copy.dmg"), 0) == 0 else { return }
        let scan = scanner(fixture).scan()
        #expect(scan.items.count == 2)
        for item in scan.items {
            #expect(item.kind == .diskImage)
            #expect(item.frees < 16 * 1024)
        }
    }

    @Test("Sorted by kind, by size and by when they were last opened")
    func classification() {
        #expect(FileKind.of("a.zip") == .archive)
        #expect(FileKind.of("a.tar.gz") == .archive)
        #expect(FileKind.of("a.dmg") == .diskImage)
        #expect(FileKind.of("a.ISO") == .diskImage)
        #expect(FileKind.of("a.mkv") == .video)
        #expect(FileKind.of("a.flac") == .audio)
        #expect(FileKind.of("a.heic") == .picture)
        #expect(FileKind.of("Library.photoslibrary") == .picture)
        #expect(FileKind.of("a.key") == .document)
        #expect(FileKind.of("a.pdf") == .document)
        #expect(FileKind.of("Big.app") == .other)
        #expect(FileKind.of("no-extension") == .other)
        #expect(FileKind.of("a.qqqzzz") == .other)

        #expect(SizeBucket(bytes: 50 * Clutter.megabyte) == .upTo100MB)
        #expect(SizeBucket(bytes: 100 * Clutter.megabyte) == .upTo1GB)
        #expect(SizeBucket(bytes: 999 * Clutter.megabyte) == .upTo1GB)
        #expect(SizeBucket(bytes: 1_000 * Clutter.megabyte) == .over1GB)
        #expect(SizeBucket.upTo100MB.title() == "50 MB to 100 MB")

        let now = Date()
        let day: TimeInterval = 24 * 60 * 60
        #expect(LastOpened(nil, now: now) == .unknown)
        #expect(LastOpened(now.addingTimeInterval(-day), now: now) == .thisWeek)
        #expect(LastOpened(now.addingTimeInterval(-8 * day), now: now) == .overAWeek)
        #expect(LastOpened(now.addingTimeInterval(-40 * day), now: now) == .overAMonth)
        #expect(LastOpened(now.addingTimeInterval(-200 * day), now: now) == .overSixMonths)
        #expect(LastOpened(now.addingTimeInterval(-400 * day), now: now) == .overAYear)
    }

    @Test("When it was last opened comes from what macOS keeps beside the file")
    func lastOpened() throws {
        let fixture = try Fixture()
        let path = try fixture.file("Movies/old.mov", bytes: Self.big)
        let opened = Date(timeIntervalSince1970: 1_600_000_000.5)
        var time = (Int64(1_600_000_000), Int64(500_000_000))
        let value = withUnsafeBytes(of: &time) { Data($0) }
        #expect(ExtendedAttributes.set("com.apple.lastuseddate#PS", value, on: path))
        let read = try #require(FileDates.recordedLastOpened(path))
        #expect(abs(read.timeIntervalSince(opened)) < 0.001)

        let scan = scanner(fixture, dates: FileDates(lastOpened: FileDates.recordedLastOpened, added: { _ in nil })).scan()
        #expect(scan.items.first?.lastOpened.map { abs($0.timeIntervalSince(opened)) < 0.001 } == true)
        #expect(scan.items.first?.opened == .overAYear)
        #expect(FileDates.recordedLastOpened(try fixture.file("never-opened")) == nil)
    }

    @Test("Shown in groups with nothing ticked, and each goes to the Trash whole")
    func review() throws {
        let fixture = try Fixture()
        try fixture.file("Movies/film.mov", bytes: Self.big)
        try fixture.file("Music/song.flac", bytes: Self.big)
        try fixture.file("Downloads/Big.app/Contents/MacOS/Big", bytes: Self.big)
        let scan = scanner(fixture).scan()
        let groups = scan.resultGroups(by: .kind)
        #expect(Set(groups.map(\.id)) == ["large-old-kind-video", "large-old-kind-audio", "large-old-kind-other"])
        #expect(groups.allSatisfy { $0.removal == .trash && !$0.needsAdmin })
        #expect(groups.flatMap(\.items).allSatisfy { !$0.selected })
        #expect(scan.resultGroups(by: .size).map(\.id) == ["large-old-size-upTo100MB"])
        #expect(scan.resultGroups(by: .lastOpened).map(\.id) == ["large-old-opened-unknown"])

        let app = try #require(scan.items.first { $0.isPackage })
        #expect(app.trashRequest.scope == .item)
        #expect(app.trashRequest.removal == .trash)
        let item = try #require(groups.flatMap(\.items).first { $0.path == app.path })
        #expect(item.clutterTrashRequest == app.trashRequest)
        let outcome = fixture.remover().remove(app.trashRequest)
        #expect(outcome.skipped.isEmpty)
        #expect(outcome.trashed.count == 1)
        #expect(!fixture.exists("Downloads/Big.app"))
    }

    @Test("Stopping part of the way says so")
    func stopping() throws {
        let fixture = try Fixture()
        try fixture.file("Movies/film.mov", bytes: Self.big)
        let scan = scanner(fixture).scan(shouldStop: { true })
        #expect(scan.isPartial)
        #expect(scan.items.isEmpty)
    }
}
