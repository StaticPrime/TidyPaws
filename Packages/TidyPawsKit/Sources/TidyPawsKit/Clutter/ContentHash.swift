import CryptoKit
import Foundation

/// Reads files to tell whether they hold the same bytes. Only files on this Mac are read: one that's only in iCloud is
/// never opened, so nothing is downloaded to compare it. Reads go round the disk cache, so hashing a folder of films
/// doesn't push everything else out of memory.
public enum ContentHash {
    /// How much is read at a time.
    static let chunk = 1 << 20
    /// How much of each end of a file the quick look reads.
    static let edge = 4096

    /// A digest of a file's length and its first and last 4 KB, which tells most files of the same length apart
    /// without reading them through (as czkawka does).
    static func edges(of path: String) -> Data? {
        guard let file = OpenFile(path) else { return nil }
        defer { file.close() }
        var hasher = SHA256()
        withUnsafeBytes(of: file.size.littleEndian) { hasher.update(bufferPointer: $0) }
        var buffer = [UInt8](repeating: 0, count: edge)
        let ends: [Int64] = file.size > Int64(edge) ? [0, file.size - Int64(edge)] : [0]
        for offset in ends {
            let read = buffer.withUnsafeMutableBytes { file.read(into: $0, at: offset) }
            guard read >= 0 else { return nil }
            buffer.withUnsafeBytes { hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: $0[..<read])) }
        }
        return Data(hasher.finalize())
    }

    /// The SHA-256 of everything in a file, read 1 MB at a time. Nil if it couldn't be read through, or `shouldStop`
    /// said to stop.
    public static func sha256(of path: String, shouldStop: () -> Bool = { false }) -> Data? {
        guard let file = OpenFile(path) else { return nil }
        defer { file.close() }
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount: chunk, alignment: 16)
        defer { buffer.deallocate() }
        var hasher = SHA256()
        var offset: Int64 = 0
        while true {
            if shouldStop() { return nil }
            let read = file.read(into: buffer, at: offset)
            guard read >= 0 else { return nil }
            if read == 0 { break }
            hasher.update(bufferPointer: UnsafeRawBufferPointer(rebasing: buffer[..<read]))
            offset += Int64(read)
        }
        // A file that grew or shrank while it was read isn't the one that was measured.
        guard offset == file.size else { return nil }
        return Data(hasher.finalize())
    }

    /// Whether two files hold exactly the same bytes, compared byte for byte: what's checked just before a duplicate
    /// goes, however sure the hashes were. False if either can't be read through, or `shouldStop` said to stop.
    public static func identical(_ first: String, _ second: String, shouldStop: () -> Bool = { false }) -> Bool {
        guard let one = OpenFile(first) else { return false }
        defer { one.close() }
        guard let other = OpenFile(second) else { return false }
        defer { other.close() }
        guard one.size == other.size else { return false }
        let left = UnsafeMutableRawBufferPointer.allocate(byteCount: chunk, alignment: 16)
        defer { left.deallocate() }
        let right = UnsafeMutableRawBufferPointer.allocate(byteCount: chunk, alignment: 16)
        defer { right.deallocate() }
        var offset: Int64 = 0
        while offset < one.size {
            if shouldStop() { return false }
            let read = one.read(into: left, at: offset)
            guard read > 0, other.read(into: right, at: offset) == read,
                  memcmp(left.baseAddress!, right.baseAddress!, read) == 0 else { return false }
            offset += Int64(read)
        }
        return true
    }

    /// The digest written as people and file names read it.
    public static func hex(_ digest: Data) -> String { digest.map { String(format: "%02x", $0) }.joined() }

    /// A plain file opened for reading, never through a link, and only if it's all on this Mac.
    struct OpenFile {
        let descriptor: Int32
        let size: Int64

        init?(_ path: String) {
            let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
            guard descriptor >= 0 else { return nil }
            var info = stat()
            guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_flags & Walker.datalessFlag == 0 else {
                Darwin.close(descriptor)
                return nil
            }
            _ = fcntl(descriptor, F_NOCACHE, 1)
            self.descriptor = descriptor
            size = Int64(info.st_size)
        }

        /// Fills as much of `buffer` as the file has from `offset`: fewer bytes only at its end. -1 on an error.
        func read(into buffer: UnsafeMutableRawBufferPointer, at offset: Int64) -> Int {
            var filled = 0
            while filled < buffer.count {
                let read = pread(descriptor, buffer.baseAddress! + filled, buffer.count - filled, off_t(offset) + off_t(filled))
                if read < 0 {
                    if errno == EINTR { continue }
                    return -1
                }
                if read == 0 { break }
                filled += read
            }
            return filled
        }

        func close() { Darwin.close(descriptor) }
    }
}

/// The SHA-256s Duplicates has worked out, remembered by the file they belong to (its device and inode) and by its
/// length and last change, so a file that hasn't changed is never read through twice. The Helper keeps a snapshot
/// between scans; anything that changed simply isn't found in it.
public final class HashCache: @unchecked Sendable {
    public struct Key: Codable, Sendable, Hashable {
        public var device: Int32
        public var inode: UInt64
        public var size: Int64
        /// The last change to what's in it, in nanoseconds since 1970.
        public var modified: Int64

        public init(device: Int32, inode: UInt64, size: Int64, modified: Int64) {
            self.device = device
            self.inode = inode
            self.size = size
            self.modified = modified
        }
    }

    public struct Snapshot: Codable, Sendable, Equatable {
        public struct Entry: Codable, Sendable, Equatable {
            public var key: Key
            public var digest: Data

            public init(key: Key, digest: Data) {
                self.key = key
                self.digest = digest
            }
        }

        public var entries: [Entry]

        public init(entries: [Entry] = []) { self.entries = entries }
    }

    /// The most it remembers. Past it, what was used longest ago is forgotten first.
    public let limit: Int
    private let lock = NSLock()
    private var digests: [Key: (digest: Data, used: Int)] = [:]
    private var uses = 0

    public init(snapshot: Snapshot = Snapshot(), limit: Int = 100_000) {
        self.limit = max(limit, 1)
        for entry in snapshot.entries.suffix(self.limit) {
            uses += 1
            digests[entry.key] = (entry.digest, uses)
        }
    }

    public var count: Int { lock.withLock { digests.count } }

    public func digest(for key: Key) -> Data? {
        lock.withLock {
            guard let found = digests[key] else { return nil }
            uses += 1
            digests[key] = (found.digest, uses)
            return found.digest
        }
    }

    public func store(_ digest: Data, for key: Key) {
        lock.withLock {
            uses += 1
            digests[key] = (digest, uses)
            guard digests.count > limit else { return }
            // Forgets the least recently used quarter at once, so this doesn't happen on every store.
            let keep = limit - limit / 4
            let byUse = digests.sorted { $0.value.used > $1.value.used }
            digests = Dictionary(uniqueKeysWithValues: byUse.prefix(keep).map { ($0.key, $0.value) })
        }
    }

    /// Everything it remembers, least recently used first, to keep until the next scan.
    public func snapshot() -> Snapshot {
        lock.withLock {
            Snapshot(entries: digests.sorted { $0.value.used < $1.value.used }
                .map { Snapshot.Entry(key: $0.key, digest: $0.value.digest) })
        }
    }
}
