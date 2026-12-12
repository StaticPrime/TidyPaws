import Foundation

/// Reads what's in one folder, with all Space Map needs to know about each item, in as few calls as it can.
/// `getattrlistbulk` hands over the details of dozens of items at a time, where `readdir` and `lstat` take two calls for
/// each one; file systems that can't answer it get `readdir` and `lstat` instead. Only the folder itself is ever opened,
/// never a file, so nothing that's only in the cloud is downloaded.
struct DirectoryReader: Sendable {
    /// One item in a folder.
    struct Entry: Sendable, Equatable {
        enum Kind: Sendable, Equatable { case file, folder, link, other }

        var name: String
        var kind: Kind
        var device: Int32
        var inode: UInt64
        var links: Int
        var flags: UInt32
        /// The space it takes on disk: what a sparse file really holds, and nothing for what's only in the cloud.
        var allocated: Int64
        /// How long it says it is, wherever its data is kept.
        var logical: Int64
        var modified: Date
        /// Another volume is mounted here. `getattrlistbulk` describes a mount point as the folder underneath it, with
        /// that folder's device, so this is the only way to tell.
        var isMountPoint: Bool

        /// Only in iCloud (or another cloud), not on this Mac.
        var isDataless: Bool { flags & Walker.datalessFlag != 0 }

        init(name: String, kind: Kind, device: Int32 = 1, inode: UInt64 = 0, links: Int = 1, flags: UInt32 = 0,
             allocated: Int64 = 0, logical: Int64? = nil, modified: Date = Date(timeIntervalSince1970: 0),
             isMountPoint: Bool = false) {
            self.name = name
            self.kind = kind
            self.device = device
            self.inode = inode
            self.links = links
            self.flags = flags
            self.allocated = allocated
            self.logical = logical ?? allocated
            self.modified = modified
            self.isMountPoint = isMountPoint
        }

        init(name: String, info: stat) {
            let kind: Kind = switch info.st_mode & S_IFMT {
            case S_IFREG: .file
            case S_IFDIR: .folder
            case S_IFLNK: .link
            default: .other
            }
            let time = info.st_mtimespec
            self.init(name: name, kind: kind, device: info.st_dev, inode: info.st_ino, links: Int(info.st_nlink),
                      flags: info.st_flags, allocated: Int64(info.st_blocks) * 512, logical: Int64(info.st_size),
                      modified: Date(timeIntervalSince1970: TimeInterval(time.tv_sec) + TimeInterval(time.tv_nsec) / 1e9))
        }
    }

    enum Outcome: Sendable, Equatable {
        case complete
        /// The folder couldn't be opened or read through, with the error that stopped it.
        case unreadable(Int32)
        /// Reading it took longer than it was given. What was read is dropped, as a network volume caught in a loop
        /// hands over the same items again and again.
        case timedOut
        case stopped
    }

    struct Listing: Sendable {
        /// The device of the folder itself, as it is once opened: a mount point leads to another one.
        var device: Int32
        var entries: [Entry]
        var outcome: Outcome
    }

    /// How much `getattrlistbulk` hands over at a time.
    var bufferSize = 32 * 1024
    /// Whether to ask `getattrlistbulk` at all, rather than going straight to `readdir` and `lstat`.
    var usesBulk = true

    /// Everything in the folder at `path`, which is never followed if it's a link. `timeout` is how long it may take,
    /// measured between batches, and `shouldStop` is asked as often.
    func read(_ path: String, timeout: TimeInterval, shouldStop: () -> Bool) -> Listing {
        let started = DispatchTime.now().uptimeNanoseconds
        let allowed = timeout.isFinite ? UInt64(max(0, min(timeout, 1e9)) * 1e9) : .max
        let isLate = { DispatchTime.now().uptimeNanoseconds - started > allowed }

        let descriptor = open(path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return Listing(device: 0, entries: [], outcome: .unreadable(errno)) }
        var info = stat()
        guard fstat(descriptor, &info) == 0 else {
            let error = errno
            close(descriptor)
            return Listing(device: 0, entries: [], outcome: .unreadable(error))
        }
        if usesBulk, let listing = readInBulk(descriptor, device: info.st_dev, isLate: isLate, shouldStop: shouldStop) {
            close(descriptor)
            return listing
        }
        return readOneByOne(descriptor, device: info.st_dev, isLate: isLate, shouldStop: shouldStop)
    }

    // MARK: getattrlistbulk

    private static let commonAttributes = attrgroup_t(truncatingIfNeeded: ATTR_CMN_RETURNED_ATTRS)
        | attrgroup_t(truncatingIfNeeded: ATTR_CMN_NAME | ATTR_CMN_ERROR | ATTR_CMN_DEVID | ATTR_CMN_OBJTYPE
            | ATTR_CMN_MODTIME | ATTR_CMN_FLAGS | ATTR_CMN_FILEID)
    private static let folderAttributes = attrgroup_t(truncatingIfNeeded: ATTR_DIR_MOUNTSTATUS)
    private static let fileAttributes = attrgroup_t(truncatingIfNeeded: ATTR_FILE_LINKCOUNT | ATTR_FILE_TOTALSIZE
        | ATTR_FILE_ALLOCSIZE)

    /// Nil when the file system can't answer `getattrlistbulk`, so the caller reads the folder the slow way instead.
    private func readInBulk(_ descriptor: Int32, device: Int32, isLate: () -> Bool,
                            shouldStop: () -> Bool) -> Listing? {
        var request = attrlist()
        request.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        request.commonattr = Self.commonAttributes
        request.dirattr = Self.folderAttributes
        request.fileattr = Self.fileAttributes
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: max(bufferSize, 1024), alignment: 8)
        defer { buffer.deallocate() }
        var entries: [Entry] = []
        var isFirst = true
        while true {
            let count = getattrlistbulk(descriptor, &request, buffer.baseAddress, buffer.count, 0)
            if count < 0 {
                let error = errno
                if isFirst, error == EACCES || error == ENOTSUP || error == EINVAL { return nil }
                return Listing(device: device, entries: entries, outcome: .unreadable(error))
            }
            isFirst = false
            if count == 0 { return Listing(device: device, entries: entries, outcome: .complete) }
            var offset = 0
            for _ in 0..<count {
                guard offset + 4 <= buffer.count else { break }
                let length = Int(buffer.loadUnaligned(fromByteOffset: offset, as: UInt32.self))
                guard length > 0, offset + length <= buffer.count else { break }
                if let entry = parse(buffer, from: offset, length: length, descriptor: descriptor) {
                    entries.append(entry)
                }
                offset += length
            }
            if shouldStop() { return Listing(device: device, entries: [], outcome: .stopped) }
            if isLate() { return Listing(device: device, entries: [], outcome: .timedOut) }
        }
    }

    /// One item's details, packed as `getattrlist` packs them: its length, which attributes came back, the error (if it
    /// was asked for), then each attribute in the order of its bit, on 4-byte boundaries.
    private func parse(_ buffer: UnsafeMutableRawBufferPointer, from start: Int, length: Int,
                       descriptor: Int32) -> Entry? {
        let end = start + length
        var at = start + 4
        guard at + MemoryLayout<attribute_set_t>.size <= end else { return nil }
        let returned = buffer.loadUnaligned(fromByteOffset: at, as: attribute_set_t.self)
        at += MemoryLayout<attribute_set_t>.size
        func has(_ group: attrgroup_t, _ attribute: some BinaryInteger) -> Bool {
            group & attrgroup_t(truncatingIfNeeded: attribute) != 0
        }
        func next<T>(_ type: T.Type) -> T? {
            guard at + MemoryLayout<T>.size <= end else { return nil }
            defer { at += MemoryLayout<T>.size }
            return buffer.loadUnaligned(fromByteOffset: at, as: T.self)
        }

        var error: UInt32 = 0
        if has(returned.commonattr, ATTR_CMN_ERROR) { error = next(UInt32.self) ?? 0 }
        guard has(returned.commonattr, ATTR_CMN_NAME) else { return nil }
        let nameAt = at
        guard let reference = next(attrreference_t.self) else { return nil }
        let nameStart = nameAt + Int(reference.attr_dataoffset)
        let nameLength = Int(reference.attr_length) - 1 // without its closing zero
        guard nameLength > 0, nameStart >= start, nameStart + nameLength <= end else { return nil }
        let name = String(decoding: UnsafeRawBufferPointer(rebasing: buffer[nameStart..<(nameStart + nameLength)]),
                          as: UTF8.self)
        // What couldn't be described in bulk is asked about on its own.
        if error != 0 { return Self.lookUp(name, in: descriptor) }

        var entry = Entry(name: name, kind: .other)
        let common = returned.commonattr
        if has(common, ATTR_CMN_DEVID) { entry.device = next(Int32.self) ?? 0 }
        if has(common, ATTR_CMN_OBJTYPE) {
            entry.kind = switch next(UInt32.self) ?? 0 {
            case 1: .file   // VREG
            case 2: .folder // VDIR
            case 5: .link   // VLNK
            default: .other
            }
        }
        if has(common, ATTR_CMN_MODTIME), let seconds = next(Int.self), let nanoseconds = next(Int.self) {
            entry.modified = Date(timeIntervalSince1970: TimeInterval(seconds) + TimeInterval(nanoseconds) / 1e9)
        }
        if has(common, ATTR_CMN_FLAGS) { entry.flags = next(UInt32.self) ?? 0 }
        if has(common, ATTR_CMN_FILEID) { entry.inode = next(UInt64.self) ?? 0 }
        if has(returned.dirattr, ATTR_DIR_MOUNTSTATUS) {
            entry.isMountPoint = (next(UInt32.self) ?? 0) & UInt32(DIR_MNTSTATUS_MNTPOINT) != 0
        }
        let file = returned.fileattr
        if has(file, ATTR_FILE_LINKCOUNT) { entry.links = Int(next(UInt32.self) ?? 1) }
        if has(file, ATTR_FILE_TOTALSIZE) { entry.logical = next(Int64.self) ?? 0 }
        if has(file, ATTR_FILE_ALLOCSIZE) { entry.allocated = next(Int64.self) ?? 0 }
        return entry
    }

    // MARK: readdir and lstat

    /// Reads the folder one item at a time. It takes over `descriptor`, and closes it.
    private func readOneByOne(_ descriptor: Int32, device: Int32, isLate: () -> Bool,
                              shouldStop: () -> Bool) -> Listing {
        guard let folder = fdopendir(descriptor) else {
            let error = errno
            close(descriptor)
            return Listing(device: device, entries: [], outcome: .unreadable(error))
        }
        defer { closedir(folder) }
        var entries: [Entry] = []
        var refused: Int32 = 0
        var count = 0
        while true {
            errno = 0
            guard let item = readdir(folder) else {
                if errno != 0 { return Listing(device: device, entries: entries, outcome: .unreadable(errno)) }
                break
            }
            let length = Int(item.pointee.d_namlen)
            let name = withUnsafeBytes(of: item.pointee.d_name) { String(decoding: $0.prefix(length), as: UTF8.self) }
            if name == "." || name == ".." { continue }
            if let entry = Self.lookUp(name, in: dirfd(folder)) {
                entries.append(entry)
            } else if errno == EACCES || errno == EPERM {
                refused = errno
            }
            count += 1
            if count % 64 == 0 {
                if shouldStop() { return Listing(device: device, entries: [], outcome: .stopped) }
                if isLate() { return Listing(device: device, entries: [], outcome: .timedOut) }
            }
        }
        // A folder that may be listed but not looked into gives names without sizes.
        return Listing(device: device, entries: entries, outcome: refused != 0 ? .unreadable(refused) : .complete)
    }

    /// `lstat` of one item in an open folder.
    private static func lookUp(_ name: String, in descriptor: Int32) -> Entry? {
        var info = stat()
        guard fstatat(descriptor, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else { return nil }
        return Entry(name: name, info: info)
    }
}
