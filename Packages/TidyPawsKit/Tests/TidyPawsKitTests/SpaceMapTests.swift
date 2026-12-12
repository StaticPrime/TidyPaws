import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Space Map: walking a disk into a tree of sizes")
struct SpaceMapTests {
    /// What everything under `path` takes on disk, counted the plain way, for comparing with the tree.
    func allocated(under path: String) -> Int64 {
        var total: Int64 = 0
        Walker().walk(path) { item in
            if item.kind != .folder { total += item.allocated }
            return .goOn
        }
        return total
    }

    @Test("Sizes add up from the bottom, and a level lists what's in a folder largest first")
    func sizesAndLevels() throws {
        let fixture = try Fixture()
        let top = try fixture.folder("top")
        try fixture.file("top/a/one", bytes: 64 * 1024)
        try fixture.file("top/a/two", bytes: 16 * 1024)
        try fixture.file("top/b/three", bytes: 128 * 1024)
        try fixture.file("top/c.txt", bytes: 4 * 1024)
        try fixture.folder("top/empty")

        let tree = SpaceWalker(neverTouch: fixture.neverTouch).sizeTree(of: top)
        #expect(tree.bytes == allocated(under: top))
        #expect(tree.items == 4)
        #expect(tree.unreadable.isEmpty)
        #expect(!tree.isPartial)

        let level = try #require(tree.level(top))
        #expect(level.entry.path == top)
        #expect(level.entry.bytes == tree.bytes)
        #expect(level.children.map(\.name) == ["b", "a", "c.txt", "empty"])
        let a = try #require(level.children.first { $0.name == "a" })
        #expect(a.kind == .folder)
        #expect(a.items == 2)
        #expect(a.hasChildren)
        #expect(a.path == top + "/a")
        #expect(a.bytes == allocated(under: top + "/a"))
        #expect(level.children.first { $0.name == "empty" }?.hasChildren == false)
        #expect(level.children.first { $0.name == "c.txt" }?.kind == .file)
        #expect(level.trail.last?.path == top)

        let inner = try #require(tree.level(top + "/a"))
        #expect(inner.children.map(\.name) == ["one", "two"])
        #expect(inner.trail.map(\.name) == ["top", "a"])
        #expect(inner.trail.map(\.path) == [top, top + "/a"])
    }

    @Test("A package such as an app is one item, measured whole")
    func packages() throws {
        let fixture = try Fixture()
        let top = try fixture.folder("top")
        try fixture.file("top/Thing.app/Contents/MacOS/Thing", bytes: 32 * 1024)
        try fixture.file("top/Thing.app/Contents/Info.plist", bytes: 1024)
        try fixture.file("top/loose", bytes: 1024)

        let tree = SpaceWalker(neverTouch: nil).sizeTree(of: top)
        #expect(tree.bytes == allocated(under: top))
        // The top, the app and the loose file: nothing inside the app is kept.
        #expect(tree.nodeCount == 3)
        let app = try #require(tree.level(top)?.children.first)
        #expect(app.name == "Thing.app")
        #expect(app.kind == .package)
        #expect(app.items == 2)
        #expect(!app.hasChildren)
        #expect(app.bytes == allocated(under: top + "/Thing.app"))
        #expect(tree.level(top + "/Thing.app")?.children == [])
        #expect(SpaceWalker.isPackage("Photos Library.photoslibrary"))
        #expect(!SpaceWalker.isPackage(".app"))
        #expect(!SpaceWalker.isPackage("Folder"))
        #expect(!SpaceWalker.isPackage("com.apple.iWork.Pages"))
        #expect(!SpaceWalker.isPackage("com.example.app"))
        #expect(SpaceWalker.isPackage("Quarterly Report.Pages"))
        #expect(SpaceWalker.isPackage("Foo.Bar.app"))
    }

    @Test("A file with hard links counts once")
    func hardLinks() throws {
        let fixture = try Fixture()
        let top = try fixture.folder("top")
        let first = try fixture.file("top/first", bytes: 256 * 1024)
        try fixture.folder("top/sub")
        #expect(link(first, top + "/sub/second") == 0)
        let one = try #require(Walker.Item.at(first)).allocated
        let tree = SpaceWalker(neverTouch: nil).sizeTree(of: top)
        #expect(tree.bytes == one)
        #expect(tree.items == 2)
    }

    @Test("A sparse file counts what it really holds")
    func sparseFiles() throws {
        let fixture = try Fixture()
        let top = try fixture.folder("top")
        let path = top + "/disk.raw"
        let descriptor = open(path, O_CREAT | O_WRONLY, 0o644)
        #expect(descriptor >= 0)
        #expect(ftruncate(descriptor, 1 << 30) == 0)
        _ = "written".withCString { write(descriptor, $0, 7) }
        close(descriptor)
        let tree = SpaceWalker(neverTouch: nil).sizeTree(of: top)
        #expect(tree.bytes < 1 << 20)
        #expect(tree.bytes == allocated(under: top))
    }

    @Test("readdir and lstat find what getattrlistbulk finds")
    func fallback() throws {
        let fixture = try Fixture()
        let top = try fixture.folder("top")
        for index in 0..<40 {
            try fixture.file("top/f\(index % 5)/file \(index)", bytes: 1024 * (index + 1))
        }
        try fixture.file("top/Thing.app/Contents/Info.plist", bytes: 2048)
        symlink(top + "/f0", top + "/link")

        let bulk = SpaceWalker(neverTouch: nil).sizeTree(of: top)
        var slow = SpaceWalker(neverTouch: nil)
        let reader = DirectoryReader(usesBulk: false)
        slow.reader = { path, timeout, shouldStop in reader.read(path, timeout: timeout, shouldStop: shouldStop) }
        let oneByOne = slow.sizeTree(of: top)

        #expect(bulk.bytes == oneByOne.bytes)
        #expect(bulk.items == oneByOne.items)
        #expect(bulk.nodeCount == oneByOne.nodeCount)
        #expect(bulk.level(top) == oneByOne.level(top))
        #expect(bulk.level(top + "/f3") == oneByOne.level(top + "/f3"))
        #expect(bulk.level(top)?.children.first { $0.name == "link" }?.kind == .file)

        // And item by item, the details agree.
        let fast = DirectoryReader().read(top + "/f1", timeout: 10) { false }
        let plain = DirectoryReader(usesBulk: false).read(top + "/f1", timeout: 10) { false }
        #expect(fast.outcome == .complete)
        #expect(fast.entries.sorted { $0.name < $1.name } == plain.entries.sorted { $0.name < $1.name })
    }

    @Test("One worker or several make the same tree")
    func parallel() throws {
        let fixture = try Fixture()
        let top = try fixture.folder("top")
        for folder in 0..<24 {
            for file in 0..<8 {
                try fixture.file("top/d\(folder)/e\(folder % 3)/f\(file)", bytes: 512 * (folder + file + 1))
            }
        }
        let serial = SpaceWalker(workers: 1, neverTouch: nil).sizeTree(of: top)
        let parallel = SpaceWalker(workers: 6, neverTouch: nil).sizeTree(of: top)
        #expect(serial.bytes == allocated(under: top))
        #expect(parallel.bytes == serial.bytes)
        #expect(parallel.items == serial.items)
        #expect(parallel.nodeCount == serial.nodeCount)
        #expect(parallel.level(top) == serial.level(top))
        #expect(parallel.level(top + "/d7/e1") == serial.level(top + "/d7/e1"))
    }

    @Test("Folders it can't look inside are counted and named, and the rest is still walked")
    func unreadable() throws {
        guard geteuid() != 0 else { return }
        let fixture = try Fixture()
        let top = try fixture.folder("top")
        try fixture.file("top/locked/secret", bytes: 8192)
        try fixture.file("top/open/fine", bytes: 8192)
        #expect(chmod(top + "/locked", 0) == 0)
        defer { chmod(top + "/locked", 0o755) }
        let tree = SpaceWalker(neverTouch: nil).sizeTree(of: top)
        #expect(tree.unreadable == [top + "/locked"])
        #expect(tree.entry(at: top + "/locked")?.isUnreadable == true)
        #expect(tree.entry(at: top + "/open")?.isUnreadable == false)
        #expect(tree.bytes == allocated(under: top + "/open"))
    }

    @Test("What's on the never-touch list is marked protected")
    func protected() throws {
        let fixture = try Fixture()
        try fixture.file("Library/Keychains/login.keychain-db")
        try fixture.file("Library/Caches/com.example.app/cache.db")
        try fixture.file("Documents/notes.txt")
        try fixture.file("Documents/1Password Backup.zip")
        try fixture.file(".netrc")
        let tree = SpaceWalker(neverTouch: fixture.neverTouch).sizeTree(of: fixture.home)
        func isProtected(_ relative: String) -> Bool? { tree.entry(at: fixture.path(relative))?.isProtected }
        #expect(tree.entry(at: fixture.home)?.isProtected == true)
        #expect(isProtected("Library") == true)
        #expect(isProtected("Library/Keychains") == true)
        #expect(isProtected("Library/Keychains/login.keychain-db") == true)
        #expect(isProtected("Library/Caches") == true)
        #expect(isProtected("Library/Caches/com.example.app") == false)
        #expect(isProtected("Library/Caches/com.example.app/cache.db") == false)
        #expect(isProtected("Documents/notes.txt") == false)
        // Files are judged by their own names and paths too.
        #expect(isProtected("Documents/1Password Backup.zip") == true)
        #expect(isProtected(".netrc") == true)
        #expect(tree.level(fixture.path("Documents"))?.children.map(\.isProtected) == [true, false])
        let keychains = try #require(tree.level(fixture.path("Library"))?.children.first { $0.name == "Keychains" })
        #expect(!keychains.canBeSelected)
    }

    @Test("Beyond the cap, the smaller items come together as one")
    func smallerItems() throws {
        let fixture = try Fixture()
        let top = try fixture.folder("top")
        for index in 1...30 { try fixture.file("top/f\(index)", bytes: index * 8192) }
        let tree = SpaceWalker(neverTouch: nil).sizeTree(of: top)
        let level = try #require(tree.level(top, cap: 10))
        #expect(level.children.count == 11)
        #expect(level.children.prefix(10).map(\.name) == (21...30).reversed().map { "f\($0)" })
        let rest = try #require(level.children.last)
        #expect(rest.kind == .smallerItems)
        #expect(rest.name == "20 smaller items")
        #expect(rest.grouped == 20)
        #expect(rest.items == 20)
        #expect(rest.path == nil)
        #expect(!rest.canBeSelected)
        #expect(level.children.reduce(0) { $0 + $1.bytes } == level.entry.bytes)
        #expect(tree.level(top, cap: 29)?.children.last?.name == "1 smaller item")
        #expect(tree.level(top, cap: 30)?.children.count == 30)
        #expect(tree.level(top)?.children.count == 30)
    }

    @Test("A path is found however it's written")
    func finding() throws {
        let fixture = try Fixture()
        let top = try fixture.folder("top")
        try fixture.file("top/a/b/c")
        let tree = SpaceWalker(neverTouch: nil).sizeTree(of: top)
        #expect(tree.level(top + "/")?.entry.path == top)
        #expect(tree.entry(at: top + "/a/b/")?.path == top + "/a/b")
        if top.hasPrefix("/private/var/") {
            // The fixture is in /private/var; /var leads there too.
            #expect(tree.entry(at: String(top.dropFirst("/private".count)) + "/a/b/c")?.path == top + "/a/b/c")
        }
        #expect(tree.entry(at: top + "/a/missing") == nil)
        #expect(tree.entry(at: fixture.root) == nil)
        #expect(tree.entry(at: top + "x") == nil)
    }

    @Test("Stopping hands back what it has, marked partial")
    func stopping() throws {
        let fixture = try Fixture()
        let top = try fixture.folder("top")
        try fixture.file("top/a/one", bytes: 8192)
        let tree = SpaceWalker(neverTouch: nil).sizeTree(of: top, shouldStop: { true })
        #expect(tree.isPartial)
        #expect(tree.bytes == 0)
        #expect(tree.level(top) != nil)
    }

    @Test("Progress is reported, ending with the whole")
    func progress() throws {
        let fixture = try Fixture()
        let top = try fixture.folder("top")
        for index in 0..<20 { try fixture.file("top/d\(index)/f", bytes: 4096) }
        let heard = Heard()
        var walker = SpaceWalker(workers: 3, neverTouch: nil)
        walker.progressInterval = 0
        let tree = walker.sizeTree(of: top, progress: { heard.add($0) })
        let reports = heard.all
        #expect(reports.count > 1)
        #expect(reports.last?.bytes == tree.bytes)
        #expect(reports.last?.items == 20)
        #expect(reports.last?.folders == 21)
        #expect(reports.map(\.bytes) == reports.map(\.bytes).sorted())
    }

    @Test("A folder that takes too long is left out and named")
    func timeouts() throws {
        let fixture = try Fixture()
        let top = try fixture.folder("top")
        for index in 0..<10 { try fixture.file("top/f\(index)") }
        let listing = DirectoryReader().read(top, timeout: 0) { false }
        #expect(listing.outcome == .timedOut)
        #expect(listing.entries.isEmpty)
        let slow = DirectoryReader(usesBulk: false).read(top, timeout: 10) { false }
        #expect(slow.outcome == .complete)
        #expect(slow.entries.count == 10)

        let tree = SpaceWalker(directoryTimeout: 0, neverTouch: nil).sizeTree(of: top)
        #expect(tree.unreadable == [top])
        #expect(tree.bytes == 0)
        #expect(!tree.isPartial)
    }

    @Test("Where there's nothing, or only a file, the tree says so")
    func oddStarts() throws {
        let fixture = try Fixture()
        let missing = fixture.path("missing")
        let none = SpaceWalker(neverTouch: nil).sizeTree(of: missing)
        #expect(none.unreadable == [missing])
        #expect(none.entry(at: missing)?.isUnreadable == true)
        let file = try fixture.file("lonely", bytes: 64 * 1024)
        let one = SpaceWalker(neverTouch: nil).sizeTree(of: file)
        #expect(one.bytes == Walker.Item.at(file)?.allocated)
        #expect(one.items == 1)
        #expect(one.entry(at: file)?.kind == .file)
    }

    @Test("A quick walk of /usr/share, which is all macOS's own")
    func usrShare() throws {
        let started = Date()
        let tree = SpaceWalker(neverTouch: NeverTouch()).sizeTree(of: "/usr/share")
        #expect(tree.bytes > 0)
        #expect(tree.items > 100)
        #expect(!tree.isPartial)
        let level = try #require(tree.level("/usr/share"))
        #expect(level.entry.isProtected)
        #expect(!level.children.isEmpty)
        #expect(level.children.allSatisfy { $0.isProtected })
        #expect(level.children.map(\.bytes) == level.children.map(\.bytes).sorted(by: >))
        #expect(Date().timeIntervalSince(started) < 60)
    }

    // MARK: On a pretend disk

    @Test("What's only in the cloud counts apart, and folders only in the cloud aren't opened")
    func cloudOnly() throws {
        let disk = FakeDisk()
        disk.folder("/c", [FakeDisk.file("here", 1000), FakeDisk.inCloud("away", 5000),
                           FakeDisk.folder("Later", flags: Walker.datalessFlag), FakeDisk.folder("Sub")])
        disk.folder("/c/Sub", [FakeDisk.inCloud("deep", 300)])
        let tree = disk.walker().sizeTree(of: "/c")
        #expect(tree.bytes == 1000)
        #expect(tree.cloudBytes == 5300)
        #expect(tree.items == 3)
        #expect(!disk.read.contains("/c/Later"))
        let away = try #require(tree.entry(at: "/c/away"))
        #expect(away.isInCloud)
        #expect(away.bytes == 0)
        #expect(away.cloudBytes == 5000)
        #expect(tree.entry(at: "/c/Later")?.isInCloud == true)
        #expect(tree.entry(at: "/c/Sub")?.cloudBytes == 300)
        // In the cloud counts for nothing here, so it comes after what's on this Mac.
        #expect(tree.level("/c")?.children.first?.name == "here")
    }

    @Test("Hard links seen in different folders count once")
    func fakeHardLinks() {
        let disk = FakeDisk()
        disk.folder("/h", [FakeDisk.folder("a"), FakeDisk.folder("b"), FakeDisk.folder("Thing.app")])
        disk.folder("/h/a", [FakeDisk.file("x", 100, inode: 7, links: 3)])
        disk.folder("/h/b", [FakeDisk.file("y", 100, inode: 7, links: 3), FakeDisk.file("z", 50, inode: 8)])
        disk.folder("/h/Thing.app", [FakeDisk.file("w", 100, inode: 7, links: 3), FakeDisk.file("v", 10, inode: 9)])
        let tree = disk.walker(workers: 3).sizeTree(of: "/h")
        #expect(tree.bytes == 160)
        #expect(tree.items == 5)
    }

    @Test("It never leaves the volume it started on")
    func staysOnVolume() {
        let disk = FakeDisk()
        disk.folder("/v", [FakeDisk.file("file", 10), FakeDisk.folder("ok"), FakeDisk.folder("mnt", isMountPoint: true),
                           FakeDisk.folder("other", device: 2), FakeDisk.folder("sneaky")])
        disk.folder("/v/ok", [FakeDisk.file("fine", 20)])
        disk.folder("/v/mnt", [FakeDisk.file("big", 1_000_000)])
        disk.folder("/v/other", [FakeDisk.file("big", 1_000_000)])
        disk.folder("/v/sneaky", device: 2, [FakeDisk.file("big", 1_000_000)])
        let tree = disk.walker().sizeTree(of: "/v")
        #expect(tree.bytes == 30)
        #expect(!disk.read.contains("/v/mnt"))
        #expect(!disk.read.contains("/v/other"))
        #expect(tree.level("/v")?.children.map(\.name) == ["ok", "file"])
    }

    @Test("From /, the data volume is walked through its firmlinks and not again at /System/Volumes/Data")
    func firmlinks() {
        let disk = FakeDisk()
        disk.top("/", FakeDisk.Entry(name: "/", kind: .folder, device: 1))
        disk.top(Walker.dataVolume, FakeDisk.Entry(name: "Data", kind: .folder, device: 3))
        disk.folder("/", [FakeDisk.folder("System"), FakeDisk.folder("Users", device: 3), FakeDisk.file("kernel", 5)])
        disk.folder("/System", [FakeDisk.folder("Volumes")])
        disk.folder("/System/Volumes", [FakeDisk.folder("Data"), FakeDisk.folder("Preboot", device: 4)])
        disk.folder("/Users", device: 3, [FakeDisk.file("me", 100)])
        disk.folder(Walker.dataVolume, device: 3, [FakeDisk.folder("Users", device: 3)])
        disk.folder(Walker.dataVolume + "/Users", device: 3, [FakeDisk.file("me", 100)])
        let tree = disk.walker().sizeTree(of: "/")
        #expect(tree.bytes == 105)
        #expect(!disk.read.contains(Walker.dataVolume))
        #expect(!disk.read.contains("/System/Volumes/Preboot"))
        #expect(tree.level("/")?.trail.map(\.path) == ["/"])
        #expect(tree.entry(at: "/Users/me")?.bytes == 100)

        // Starting inside the data volume, it's walked as it is.
        let data = disk.walker().sizeTree(of: Walker.dataVolume)
        #expect(data.bytes == 100)
    }

    @Test("A folder that times out is named, and what was read of it dropped")
    func fakeTimeout() {
        let disk = FakeDisk()
        disk.folder("/t", [FakeDisk.folder("slow"), FakeDisk.file("quick", 10)])
        disk.folder("/t/slow", outcome: .timedOut, [])
        let tree = disk.walker().sizeTree(of: "/t")
        #expect(tree.unreadable == ["/t/slow"])
        #expect(tree.entry(at: "/t/slow")?.isUnreadable == true)
        #expect(tree.bytes == 10)
    }

    @Test("A folder macOS won't open because it's only in the cloud counts as in the cloud")
    func refusedDownload() {
        let disk = FakeDisk()
        disk.folder("/d", [FakeDisk.folder("pending")])
        disk.folder("/d/pending", outcome: .unreadable(EDEADLK), [])
        let tree = disk.walker().sizeTree(of: "/d")
        #expect(tree.unreadable.isEmpty)
        #expect(tree.entry(at: "/d/pending")?.isInCloud == true)
    }

    @Test("Inside a package, everything is added up, the cloud apart")
    func fakePackage() {
        let disk = FakeDisk()
        disk.folder("/p", [FakeDisk.folder("Notes.pages")])
        disk.folder("/p/Notes.pages", [FakeDisk.file("Index.zip", 40), FakeDisk.folder("Data"),
                                       FakeDisk.inCloud("preview.jpg", 70)])
        disk.folder("/p/Notes.pages/Data", [FakeDisk.file("image.png", 60)])
        let tree = disk.walker().sizeTree(of: "/p")
        let notes = tree.entry(at: "/p/Notes.pages")
        #expect(notes?.kind == .package)
        #expect(notes?.bytes == 100)
        #expect(notes?.cloudBytes == 70)
        #expect(notes?.items == 3)
        #expect(tree.nodeCount == 2)
    }

    // MARK: Volume figures

    @Test("Used, free and purgeable add up to the whole, and purgeable is never less than nothing")
    func volumeFigures() throws {
        let space = try VolumeSpace.of("/anywhere") { _ in
            VolumeSpace(total: 1000, available: 300, availableForImportantUsage: 450)
        }
        #expect(space.purgeable == 150)
        #expect(space.used == 550)
        #expect(space.used + space.purgeable + space.available == space.total)
        #expect(space.systemData(walked: 500) == 50)
        #expect(space.systemData(walked: 600) == 0)
        let odd = VolumeSpace(total: 1000, available: 300, availableForImportantUsage: 200)
        #expect(odd.purgeable == 0)
        #expect(odd.used == 700)

        let fixture = try Fixture()
        let real = try VolumeSpace.of(fixture.root)
        #expect(real.total > 0)
        #expect(real.available <= real.total)
        #expect(real.purgeable >= 0)
    }
}

/// Collects what's heard from several threads.
final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var reports: [SpaceWalkProgress] = []

    func add(_ report: SpaceWalkProgress) {
        lock.lock()
        reports.append(report)
        lock.unlock()
    }

    var all: [SpaceWalkProgress] {
        lock.lock()
        defer { lock.unlock() }
        return reports
    }
}
