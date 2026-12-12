import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Walking with several workers")
struct ParallelWalkTests {
    final class Seen: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [Walker.Item] = []
        func add(_ item: Walker.Item) { lock.withLock { items.append(item) } }
        var all: [Walker.Item] { lock.withLock { items } }
    }

    /// The details both walks report of each item, by path. A folder's links are only how many folders are in it,
    /// which the parallel walk doesn't ask for.
    static func details(_ items: [Walker.Item]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: items.map { item in
            let links = item.kind == .folder ? "-" : String(item.links)
            return (item.path, "\(item.kind) \(item.depth) \(item.device) \(item.inode) \(links) \(item.allocated) \(item.flags)")
        })
    }

    @Test("It visits what Walker does, with the same details, never following a link, a folder before what's in it")
    func same() throws {
        let fixture = try Fixture()
        let top = try fixture.folder("top")
        for folder in 0..<12 {
            for file in 0..<20 { try fixture.file("top/f\(folder)/sub/g\(file)", bytes: 100 * (file + 1)) }
        }
        try fixture.file(fixture.root + "/outside/secret")
        symlink(fixture.root + "/outside", top + "/link")
        #expect(link(top + "/f0/sub/g0", top + "/hard") == 0)
        var expected: [Walker.Item] = []
        Walker().walk(top) { item in
            expected.append(item)
            return .goOn
        }
        let seen = Seen()
        #expect(ParallelWalker().walk(top) { item in
            seen.add(item)
            return .goOn
        })
        let found = seen.all
        #expect(found.count == expected.count)
        #expect(Self.details(found) == Self.details(expected))
        #expect(!found.contains { $0.path.contains("secret") })
        #expect(found.first { $0.path == top + "/link" }?.kind == .link)
        let order = Dictionary(uniqueKeysWithValues: found.enumerated().map { ($1.path, $0) })
        #expect(order[top + "/f3"]! < order[top + "/f3/sub"]!)
        #expect(order[top + "/f3/sub"]! < order[top + "/f3/sub/g7"]!)
    }

    @Test("Skipping inside a folder, stopping, and a folder it can't read")
    func skipStopUnreadable() throws {
        let fixture = try Fixture()
        let top = try fixture.folder("top")
        try fixture.file("top/a/one")
        try fixture.file("top/b/two")
        try fixture.file("top/closed/three")
        chmod(top + "/closed", 0)
        let seen = Seen()
        let unreadable = Seen()
        #expect(ParallelWalker().walk(top, unreadable: { unreadable.add(Walker.Item.at($0)!) }) { item in
            seen.add(item)
            return item.path.hasSuffix("/a") ? .skipInside : .goOn
        })
        let names = Set(seen.all.map { ($0.path as NSString).lastPathComponent })
        #expect(names.contains("two") && names.contains("a") && !names.contains("one"))
        #expect(unreadable.all.map(\.path) == [top + "/closed"])

        let stopped = Seen()
        #expect(!ParallelWalker().walk(top) { item in
            stopped.add(item)
            return item.path.hasSuffix("/b") ? .stop : .goOn
        })
        #expect(!stopped.all.contains { $0.path.hasSuffix("/b/two") })
        #expect(!ParallelWalker().walk(top, shouldStop: { true }) { _ in .goOn })
        // A file to begin with is visited alone.
        let one = Seen()
        #expect(ParallelWalker().walk(top + "/b/two") { item in
            one.add(item)
            return .goOn
        })
        #expect(one.all.map(\.depth) == [0])
    }
}
