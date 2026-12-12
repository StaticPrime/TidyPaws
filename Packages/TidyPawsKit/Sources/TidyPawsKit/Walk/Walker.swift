import Foundation

/// Goes through a folder one item at a time, the way every TidyPaws tool looks at the disk: it never follows a link,
/// never leaves the volume it started on, and never opens a file, so nothing that's only in iCloud is downloaded.
public struct Walker: Sendable {
    /// Where macOS's writable volume is mounted. Everything on it is also reached by its usual path (`/Users/…`), which
    /// is the one TidyPaws shows and remembers.
    public static let dataVolume = "/System/Volumes/Data"

    static let datalessFlag: UInt32 = 0x4000_0000    // SF_DATALESS: in iCloud, not on this Mac
    static let restrictedFlag: UInt32 = 0x0008_0000  // SF_RESTRICTED: protected by System Integrity Protection
    static let lockedFlags: UInt32 = 0x0000_0002 | 0x0002_0000 | 0x0000_0004 | 0x0004_0000 // UF/SF_IMMUTABLE, UF/SF_APPEND

    public enum Kind: Sendable, Equatable { case file, folder, link, other }

    /// One item, as `lstat` saw it.
    public struct Item: Sendable, Equatable {
        public let path: String
        public let kind: Kind
        /// How far below the starting point: 0 for the starting point itself.
        public let depth: Int
        public let device: Int32
        public let inode: UInt64
        public let links: Int
        public let flags: UInt32
        /// The space it takes on disk.
        public let allocated: Int64
        public let modified: Date
        /// Set when a folder is visited again, after everything in it (`visitsFoldersAfter`).
        public let isLeaving: Bool

        /// Only in iCloud (or another cloud), not on this Mac.
        public var isDataless: Bool { flags & Walker.datalessFlag != 0 }
        /// Protected by System Integrity Protection, or locked so it can't be changed.
        public var isProtected: Bool { flags & (Walker.restrictedFlag | Walker.lockedFlags) != 0 }

        public init(path: String, kind: Kind, depth: Int, device: Int32, inode: UInt64, links: Int, flags: UInt32,
                    allocated: Int64, modified: Date, isLeaving: Bool = false) {
            self.path = path
            self.kind = kind
            self.depth = depth
            self.device = device
            self.inode = inode
            self.links = links
            self.flags = flags
            self.allocated = allocated
            self.modified = modified
            self.isLeaving = isLeaving
        }

        init(path: String, info: stat, depth: Int, isLeaving: Bool = false) {
            let kind: Kind = switch info.st_mode & S_IFMT {
            case S_IFREG: .file
            case S_IFDIR: .folder
            case S_IFLNK: .link
            default: .other
            }
            let time = info.st_mtimespec
            self.init(path: path, kind: kind, depth: depth, device: info.st_dev, inode: info.st_ino,
                      links: Int(info.st_nlink), flags: info.st_flags, allocated: Int64(info.st_blocks) * 512,
                      modified: Date(timeIntervalSince1970: TimeInterval(time.tv_sec) + TimeInterval(time.tv_nsec) / 1e9),
                      isLeaving: isLeaving)
        }

        /// `lstat` of one path, which is never followed if it's a link. Nil if there's nothing there.
        public static func at(_ path: String) -> Item? {
            var info = stat()
            guard lstat(path, &info) == 0 else { return nil }
            return Item(path: path, info: info, depth: 0)
        }
    }

    public enum Answer: Sendable {
        case goOn
        /// Don't look inside this folder.
        case skipInside
        case stop
    }

    /// Whether to stay on the volume the walk starts on.
    public var staysOnVolume: Bool
    /// Also visits each folder after everything in it, with `isLeaving` set: what removing a folder's contents needs.
    public var visitsFoldersAfter: Bool

    public init(staysOnVolume: Bool = true, visitsFoldersAfter: Bool = false) {
        self.staysOnVolume = staysOnVolume
        self.visitsFoldersAfter = visitsFoldersAfter
    }

    /// The usual path of something on the data volume.
    public static func usualPath(_ path: String) -> String {
        var path = path
        if path.hasPrefix(dataVolume + "/") { path.removeFirst(dataVolume.count) }
        while path.utf8.count > 1, path.hasSuffix("/") { path.removeLast() }
        return path
    }

    /// Calls `visit` with `root` and everything under it, folders before what's in them, until it answers `.stop`.
    /// `unreadable` hears each folder that couldn't be opened. Returns false if a visit stopped it.
    @discardableResult
    public func walk(_ root: String, unreadable: (String) -> Void = { _ in }, _ visit: (Item) -> Answer) -> Bool {
        let flags = FTS_PHYSICAL | FTS_NOCHDIR | (staysOnVolume ? FTS_XDEV : 0)
        guard let argument = strdup(Self.usualPath(root)) else { return true }
        defer { free(argument) }
        var arguments: [UnsafeMutablePointer<CChar>?] = [argument, nil]
        guard let tree = arguments.withUnsafeMutableBufferPointer({ fts_open($0.baseAddress!, flags, nil) }) else {
            return true
        }
        defer { fts_close(tree) }
        while let node = fts_read(tree) {
            let kind = Int32(node.pointee.fts_info)
            let path = Self.usualPath(String(cString: node.pointee.fts_path))
            let depth = Int(node.pointee.fts_level)
            switch kind {
            case FTS_DNR, FTS_ERR:
                unreadable(path)
                continue
            case FTS_DC, FTS_NS, FTS_NSOK, FTS_DOT:
                continue
            case FTS_DP:
                guard visitsFoldersAfter, let info = node.pointee.fts_statp?.pointee else { continue }
                if visit(Item(path: path, info: info, depth: depth, isLeaving: true)) == .stop { return false }
                continue
            default:
                break
            }
            guard let info = node.pointee.fts_statp?.pointee else { continue }
            let item = Item(path: path, info: info, depth: depth)
            // What's only in the cloud stays there: nothing inside a dataless folder is listed.
            if kind == FTS_D, item.isDataless {
                _ = fts_set(tree, node, FTS_SKIP)
                if visit(item) == .stop { return false }
                continue
            }
            switch visit(item) {
            case .goOn: break
            case .skipInside: if kind == FTS_D { _ = fts_set(tree, node, FTS_SKIP) }
            case .stop: return false
            }
        }
        return true
    }
}
