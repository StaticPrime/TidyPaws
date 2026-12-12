import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Walking the disk and counting space")
struct WalkTests {
    @Test("Folders before what's in them, and after when asked; links never followed")
    func order() throws {
        let fixture = try Fixture()
        let top = try fixture.folder("top")
        try fixture.file("top/a/one")
        try fixture.file("top/b/two")
        try fixture.file("/\(fixture.root)/outside/secret")
        symlink(fixture.root + "/outside", top + "/link")
        var seen: [String] = []
        Walker(visitsFoldersAfter: true).walk(top) { item in
            let name = String(item.path.dropFirst(top.count))
            seen.append((item.isLeaving ? "<" : "") + (name.isEmpty ? "." : name))
            return .goOn
        }
        #expect(seen.contains("/link"))
        #expect(!seen.contains { $0.contains("secret") })
        #expect(seen.first == ".")
        #expect(seen.last == "<.")
        #expect(seen.firstIndex(of: "/a")! < seen.firstIndex(of: "/a/one")!)
        #expect(seen.firstIndex(of: "/a/one")! < seen.firstIndex(of: "</a")!)
    }

    @Test("Skipping inside a folder, and stopping")
    func skipAndStop() throws {
        let fixture = try Fixture()
        let top = try fixture.folder("top")
        try fixture.file("top/a/one")
        try fixture.file("top/b/two")
        var seen: [String] = []
        Walker().walk(top) { item in
            seen.append((item.path as NSString).lastPathComponent)
            return item.path.hasSuffix("/a") ? .skipInside : .goOn
        }
        #expect(!seen.contains("one"))
        #expect(seen.contains("two"))
        var count = 0
        let finished = Walker().walk(top) { _ in
            count += 1
            return count == 2 ? .stop : .goOn
        }
        #expect(!finished)
        #expect(count == 2)
    }

    @Test("A file with hard links counts once, and only once all its links are going")
    func hardLinks() throws {
        let fixture = try Fixture()
        let first = try fixture.file("all/first", bytes: 64 * 1024)
        #expect(link(first, fixture.path("all/second")) == 0)
        #expect(link(first, fixture.path("one-link-here")) == 0)
        var tally = SpaceTally()
        Walker().walk(fixture.path("all")) { item in
            if item.kind == .file { tally.add(item) }
            return .goOn
        }
        // Two of its three links are in "all": removing them frees nothing.
        #expect(tally.files == 2)
        #expect(tally.bytes == 0)
        tally.add(Walker.Item.at(fixture.path("one-link-here"))!)
        #expect(tally.bytes >= 64 * 1024)
    }

    @Test("A clone shares its blocks, so removing it frees next to nothing")
    func clones() throws {
        let fixture = try Fixture()
        let original = try fixture.file("original", bytes: 256 * 1024)
        let copy = fixture.path("copy")
        guard clonefile(original, copy, 0) == 0 else {
            // Not APFS: nothing to check.
            return
        }
        let item = try #require(Walker.Item.at(copy))
        #expect(item.allocated >= 256 * 1024)
        #expect((Sizes.privateSize(of: copy) ?? .max) < 16 * 1024)
        var tally = SpaceTally()
        tally.addMeasuring(item)
        #expect(tally.bytes < 16 * 1024)
        var plain = SpaceTally()
        plain.add(item)
        #expect(plain.bytes >= 256 * 1024)
    }

    @Test("A file's own size, when it shares nothing")
    func privateSize() throws {
        let fixture = try Fixture()
        let file = try fixture.file("plain", bytes: 100 * 1024)
        let size = try #require(Sizes.privateSize(of: file))
        #expect(size >= 100 * 1024)
        #expect(Sizes.privateSize(of: fixture.path("missing")) == nil)
    }
}
