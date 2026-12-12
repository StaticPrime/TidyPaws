import CoreServices
import Foundation

/// When something was last opened and when it arrived where it is: what macOS records beside a file, read without
/// opening it. Tests give their own answers, so nothing depends on what Spotlight happens to have indexed.
public struct FileDates: Sendable {
    /// When it was last opened, if macOS noted it.
    public var lastOpened: @Sendable (String) -> Date?
    /// When it was put in the folder it's in: downloaded, copied or moved there.
    public var added: @Sendable (String) -> Date?

    public init(lastOpened: @escaping @Sendable (String) -> Date? = FileDates.recordedLastOpened,
                added: @escaping @Sendable (String) -> Date? = FileDates.recordedAdded) {
        self.lastOpened = lastOpened
        self.added = added
    }

    /// Nothing known: for scans that don't need the dates, and for tests.
    public static let none = FileDates(lastOpened: { _ in nil }, added: { _ in nil })

    /// When macOS last saw the file opened: the date it keeps beside the file (`com.apple.lastuseddate#PS`, which
    /// Launch Services writes each time an app opens it), or else Spotlight's `kMDItemLastUsedDate`.
    public static func recordedLastOpened(_ path: String) -> Date? {
        if let data = ExtendedAttributes.value("com.apple.lastuseddate#PS", of: path), let date = timespecDate(data) {
            return date
        }
        return spotlightDate(path, kMDItemLastUsedDate)
    }

    /// When the file arrived in its folder, as the disk records it (what Finder's Date Added shows), or else
    /// Spotlight's `kMDItemDateAdded`.
    public static func recordedAdded(_ path: String) -> Date? {
        FileStatus.addedTime(path) ?? spotlightDate(path, kMDItemDateAdded)
    }

    /// A `timespec` as macOS stores it in an extended attribute: seconds, then nanoseconds, each eight bytes.
    static func timespecDate(_ data: Data) -> Date? {
        guard data.count >= 8 else { return nil }
        let seconds = data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 0, as: Int64.self) }
        let nanoseconds = data.count >= 16 ? data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 8, as: Int64.self) } : 0
        guard seconds > 0 else { return nil }
        return Date(timeIntervalSince1970: TimeInterval(seconds) + TimeInterval(nanoseconds) / 1e9)
    }

    /// A date Spotlight has on record. For what it hasn't indexed, Spotlight makes a last-used date up from when the
    /// file last changed, so only a date it really keeps for the file counts.
    static func spotlightDate(_ path: String, _ key: CFString) -> Date? {
        guard let item = MDItemCreate(kCFAllocatorDefault, path as CFString),
              let names = MDItemCopyAttributeNames(item) as? [String], names.contains(key as String) else { return nil }
        return MDItemCopyAttribute(item, key) as? Date
    }
}

/// What `lstat` says of a file beyond what a walk keeps: its length in bytes, its exact times and who owns it.
struct FileStatus {
    let device: Int32
    let inode: UInt64
    let size: Int64
    let allocated: Int64
    let links: Int
    let flags: UInt32
    let mode: mode_t
    let owner: uid_t
    let group: gid_t
    let modified: timespec
    let changed: timespec
    let accessed: timespec
    let created: timespec

    var isFile: Bool { mode & S_IFMT == S_IFREG }
    var isLink: Bool { mode & S_IFMT == S_IFLNK }
    var isDataless: Bool { flags & Walker.datalessFlag != 0 }
    var isProtected: Bool { flags & (Walker.restrictedFlag | Walker.lockedFlags) != 0 }
    var modifiedDate: Date { Self.date(modified) }
    var createdDate: Date { Self.date(created) }
    /// The last change to what's in it, to the nanosecond: what a hash is remembered by.
    var modifiedNanoseconds: Int64 { Int64(modified.tv_sec) * 1_000_000_000 + Int64(modified.tv_nsec) }

    init(_ info: stat) {
        device = info.st_dev
        inode = info.st_ino
        size = Int64(info.st_size)
        allocated = Int64(info.st_blocks) * 512
        links = Int(info.st_nlink)
        flags = info.st_flags
        mode = info.st_mode
        owner = info.st_uid
        group = info.st_gid
        modified = info.st_mtimespec
        changed = info.st_ctimespec
        accessed = info.st_atimespec
        created = info.st_birthtimespec
    }

    /// `lstat` of `path`, which is never followed if it's a link.
    static func of(_ path: String) -> FileStatus? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return FileStatus(info)
    }

    /// Whether nothing about the file has changed between two looks: the same file, the same length, and neither
    /// what's in it nor what's said about it touched.
    func isUnchanged(since other: FileStatus) -> Bool {
        device == other.device && inode == other.inode && size == other.size
            && modified.tv_sec == other.modified.tv_sec && modified.tv_nsec == other.modified.tv_nsec
            && changed.tv_sec == other.changed.tv_sec && changed.tv_nsec == other.changed.tv_nsec
    }

    static func date(_ time: timespec) -> Date {
        Date(timeIntervalSince1970: TimeInterval(time.tv_sec) + TimeInterval(time.tv_nsec) / 1e9)
    }

    /// When the item arrived in its folder, as APFS and HFS+ record it.
    static func addedTime(_ path: String) -> Date? {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = attrgroup_t(bitPattern: ATTR_CMN_ADDEDTIME)
        var buffer = [UInt8](repeating: 0, count: 32)
        let status = buffer.withUnsafeMutableBytes { raw in
            getattrlist(path, &request, raw.baseAddress, raw.count, UInt32(FSOPT_NOFOLLOW))
        }
        guard status == 0 else { return nil }
        return buffer.withUnsafeBytes { raw -> Date? in
            // The answer's length, then the attribute.
            guard raw.loadUnaligned(fromByteOffset: 0, as: UInt32.self) >= 4 + UInt32(MemoryLayout<timespec>.size) else {
                return nil
            }
            let seconds = raw.loadUnaligned(fromByteOffset: 4, as: Int.self)
            let nanoseconds = raw.loadUnaligned(fromByteOffset: 4 + MemoryLayout<Int>.size, as: Int.self)
            guard seconds > 0 else { return nil }
            return Date(timeIntervalSince1970: TimeInterval(seconds) + TimeInterval(nanoseconds) / 1e9)
        }
    }
}

/// What APFS says a file shares with others: copies made in Finder share their blocks (clones) until one is changed.
public struct CloneInfo: Codable, Sendable, Equatable {
    /// The same for files that are pure clones of each other.
    public var cloneID: UInt64
    /// The bytes only this file holds: what removing it frees.
    public var privateSize: Int64

    public init(cloneID: UInt64, privateSize: Int64) {
        self.cloneID = cloneID
        self.privateSize = privateSize
    }

    /// Nil where the volume can't say (not APFS), or for anything but a file.
    public static func of(_ path: String) -> CloneInfo? {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.forkattr = attrgroup_t(ATTR_CMNEXT_PRIVATESIZE | ATTR_CMNEXT_CLONEID)
        var buffer = [UInt8](repeating: 0, count: 32)
        let options = UInt32(FSOPT_ATTR_CMN_EXTENDED) | UInt32(FSOPT_NOFOLLOW)
        let status = buffer.withUnsafeMutableBytes { raw in
            getattrlist(path, &request, raw.baseAddress, raw.count, options)
        }
        guard status == 0 else { return nil }
        return buffer.withUnsafeBytes { raw -> CloneInfo? in
            // The answer's length, then each attribute in the order of its bit: the private size, then the clone ID.
            guard raw.loadUnaligned(fromByteOffset: 0, as: UInt32.self) >= 20 else { return nil }
            return CloneInfo(cloneID: raw.loadUnaligned(fromByteOffset: 12, as: UInt64.self),
                             privateSize: raw.loadUnaligned(fromByteOffset: 4, as: Int64.self))
        }
    }
}

/// Extended attributes, read and written without following links: Finder tags, where a download came from, its
/// quarantine and the rest of what macOS keeps beside a file's bytes.
enum ExtendedAttributes {
    static let options = XATTR_NOFOLLOW

    /// The names of a file's extended attributes; nil if they couldn't be listed. What macOS hides (compression and
    /// ACLs) isn't among them.
    static func names(_ path: String) -> [String]? {
        let length = listxattr(path, nil, 0, options)
        guard length >= 0 else { return nil }
        guard length > 0 else { return [] }
        var buffer = [CChar](repeating: 0, count: length)
        let read = listxattr(path, &buffer, length, options)
        guard read >= 0 else { return nil }
        return buffer[..<read].split(separator: 0).map { String(decoding: $0.map { UInt8(bitPattern: $0) }, as: UTF8.self) }
    }

    static func value(_ name: String, of path: String) -> Data? {
        let length = getxattr(path, name, nil, 0, 0, options)
        guard length >= 0 else { return nil }
        var data = Data(count: length)
        guard length > 0 else { return data }
        let read = data.withUnsafeMutableBytes { getxattr(path, name, $0.baseAddress, length, 0, options) }
        guard read >= 0 else { return nil }
        return data.prefix(read)
    }

    @discardableResult
    static func set(_ name: String, _ value: Data, on path: String) -> Bool {
        value.withUnsafeBytes { setxattr(path, name, $0.baseAddress, value.count, 0, options) } == 0
    }

    @discardableResult
    static func remove(_ name: String, from path: String) -> Bool {
        removexattr(path, name, options) == 0
    }
}

/// Where a download came from, as macOS noted when it arrived.
public struct DownloadOrigin: Codable, Sendable, Equatable {
    /// The app that saved it, from its quarantine attribute: "Safari", "Google Chrome"…
    public var app: String?
    /// The addresses it was downloaded from, and the page that linked to it, from `kMDItemWhereFroms`.
    public var whereFrom: [String]

    public init(app: String? = nil, whereFrom: [String] = []) {
        self.app = app
        self.whereFrom = whereFrom
    }

    /// The website it came from: the host of the first address.
    public var website: String? {
        whereFrom.lazy.compactMap { URL(string: $0)?.host() }.first { !$0.isEmpty }
    }

    public static func of(_ path: String) -> DownloadOrigin {
        var origin = DownloadOrigin()
        if let data = ExtendedAttributes.value("com.apple.quarantine", of: path) {
            origin.app = quarantineAgent(data)
        }
        if let data = ExtendedAttributes.value("com.apple.metadata:kMDItemWhereFroms", of: path) {
            origin.whereFrom = whereFroms(data)
        }
        return origin
    }

    /// The agent's name in a quarantine attribute: "0083;65a1b2c3;Safari;<UUID>" is flags, time, agent and event.
    static func quarantineAgent(_ data: Data) -> String? {
        let text = String(decoding: data.prefix { $0 != 0 }, as: UTF8.self)
        let fields = text.split(separator: ";", omittingEmptySubsequences: false)
        guard fields.count >= 3 else { return nil }
        let agent = fields[2].trimmingCharacters(in: .whitespaces)
        return agent.isEmpty ? nil : agent
    }

    /// `kMDItemWhereFroms` is a property list (usually binary) holding a list of addresses.
    static func whereFroms(_ data: Data) -> [String] {
        let list = try? PropertyListSerialization.propertyList(from: data, format: nil)
        if let addresses = list as? [String] { return addresses.filter { !$0.isEmpty } }
        if let address = list as? String, !address.isEmpty { return [address] }
        return []
    }
}
