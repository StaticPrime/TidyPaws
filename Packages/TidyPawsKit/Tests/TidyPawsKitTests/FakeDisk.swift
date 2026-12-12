import Foundation
@testable import TidyPawsKit

/// A pretend disk for the Space Map walker, for what a real one can't be made to show in a test: files only in the
/// cloud, other volumes, firmlinks and folders that hang. It remembers which folders were read.
final class FakeDisk: @unchecked Sendable {
    typealias Entry = DirectoryReader.Entry

    private var listings: [String: DirectoryReader.Listing] = [:]
    private var tops: [String: Entry] = [:]
    private let lock = NSLock()
    private var reads: [String] = []

    /// A folder at `path` holding `entries`, as it reads once opened.
    func folder(_ path: String, device: Int32 = 1, outcome: DirectoryReader.Outcome = .complete, _ entries: [Entry]) {
        listings[path] = DirectoryReader.Listing(device: device, entries: entries, outcome: outcome)
        if tops[path] == nil { tops[path] = Entry(name: (path as NSString).lastPathComponent, kind: .folder, device: device) }
    }

    /// What `lstat` says of `path`, where the walk starts.
    func top(_ path: String, _ entry: Entry) { tops[path] = entry }

    /// Every folder read so far.
    var read: [String] {
        lock.lock()
        defer { lock.unlock() }
        return reads
    }

    func walker(workers: Int = 1) -> SpaceWalker {
        var walker = SpaceWalker(workers: workers, neverTouch: nil)
        walker.reader = { [self] path, _, _ in
            lock.lock()
            reads.append(path)
            lock.unlock()
            return listings[path] ?? DirectoryReader.Listing(device: 0, entries: [], outcome: .unreadable(ENOENT))
        }
        walker.inspect = { [self] path in tops[path] }
        return walker
    }

    static func file(_ name: String, _ bytes: Int64, inode: UInt64 = 0, links: Int = 1) -> Entry {
        Entry(name: name, kind: .file, inode: inode, links: links, allocated: bytes)
    }

    /// A file only in the cloud: it takes nothing here, though it says how long it is.
    static func inCloud(_ name: String, _ bytes: Int64) -> Entry {
        Entry(name: name, kind: .file, flags: Walker.datalessFlag, allocated: 0, logical: bytes)
    }

    static func folder(_ name: String, device: Int32 = 1, flags: UInt32 = 0, isMountPoint: Bool = false) -> Entry {
        Entry(name: name, kind: .folder, device: device, flags: flags, isMountPoint: isMountPoint)
    }
}
