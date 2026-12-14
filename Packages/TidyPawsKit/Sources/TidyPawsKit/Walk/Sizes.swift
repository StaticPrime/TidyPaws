import Foundation

/// How much space things take, and how much removing them would really free.
public enum Sizes {
    /// The bytes of a file no other file shares, as APFS counts them: what removing it frees. A copy made in Finder
    /// shares its blocks with the original (a clone), so removing either frees next to nothing. Nil where the volume
    /// can't say (not APFS), or for anything but a file.
    public static func privateSize(of path: String) -> Int64? {
        privateSize { request, buffer, options in getattrlist(path, &request, buffer.baseAddress, buffer.count, options) }
    }

    /// The same for the file of this name in an open folder, whatever path now leads there.
    static func privateSize(named name: String, in folder: Int32) -> Int64? {
        privateSize { request, buffer, options in
            getattrlistat(folder, name, &request, buffer.baseAddress, buffer.count, UInt(options))
        }
    }

    private static func privateSize(_ ask: (inout attrlist, UnsafeMutableRawBufferPointer, UInt32) -> Int32) -> Int64? {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE)
        var buffer = [UInt8](repeating: 0, count: 32)
        let options = UInt32(FSOPT_ATTR_CMN_EXTENDED) | UInt32(FSOPT_NOFOLLOW)
        let status = buffer.withUnsafeMutableBytes { raw in ask(&request, raw, options) }
        guard status == 0 else { return nil }
        return buffer.withUnsafeBytes { raw -> Int64? in
            // The answer's length, then the attribute, packed on a 4-byte boundary.
            let length = raw.loadUnaligned(fromByteOffset: 0, as: UInt32.self)
            guard length >= 12 else { return nil }
            return raw.loadUnaligned(fromByteOffset: 4, as: Int64.self)
        }
    }

    /// "1.2 GB", as Finder writes sizes.
    public static func text(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// Adds up what removing a set of items would free: each file once however many hard links it has, and then only once
/// every one of its links is going; only the blocks it doesn't share with clones; nothing for what's only in iCloud.
public struct SpaceTally: Sendable, Equatable {
    private struct FileKey: Hashable, Sendable {
        let device: Int32
        let inode: UInt64
    }

    public private(set) var bytes: Int64 = 0
    /// The space the files take on the drive, shared or not: what Finder shows. `bytes` is no more than this.
    public private(set) var allocated: Int64 = 0
    public private(set) var files = 0
    /// When the newest of them last changed.
    public private(set) var newest: Date?
    private var linksSeen: [FileKey: Int] = [:]

    public init() {}

    /// Counts one item. `privateSize` is what APFS says only it holds, when the caller has asked.
    public mutating func add(_ item: Walker.Item, privateSize: Int64? = nil) {
        guard !item.isDataless else { return }
        if item.kind != .folder {
            files += 1
            if newest.map({ item.modified > $0 }) ?? true { newest = item.modified }
        }
        let size = privateSize.map { min($0, item.allocated) } ?? item.allocated
        guard item.kind == .file, item.links > 1 else {
            bytes += size
            allocated += item.allocated
            return
        }
        let key = FileKey(device: item.device, inode: item.inode)
        let seen = linksSeen[key, default: 0] + 1
        linksSeen[key] = seen
        if seen == item.links {
            bytes += size
            allocated += item.allocated
        }
    }

    /// Counts a file the way removing it would: what only it holds, by APFS's count.
    public mutating func addMeasuring(_ item: Walker.Item) {
        let unshared = item.kind == .file && item.allocated > 0 ? Sizes.privateSize(of: item.path) : nil
        add(item, privateSize: unshared)
    }

    public mutating func add(_ other: SpaceTally) {
        bytes += other.bytes
        allocated += other.allocated
        files += other.files
        if let theirs = other.newest, newest.map({ theirs > $0 }) ?? true { newest = theirs }
    }
}
