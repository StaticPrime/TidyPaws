import Foundation

/// A file Similar Images found, as `lstat` saw it during the scan.
public struct ImageFile: Codable, Sendable, Equatable {
    public var path: String
    /// Its length in bytes.
    public var size: Int64
    /// The space it takes on disk.
    public var allocated: Int64
    /// How many names it has on its volume (hard links).
    public var links: Int
    public var modified: Date
    public var device: Int32
    public var inode: UInt64
    /// The last change to what's in it, to the nanosecond: part of what its print is remembered by.
    public var modifiedNanoseconds: Int64
    /// The last change to anything about it, to the nanosecond.
    var changedNanoseconds: Int64

    public init(path: String, size: Int64, allocated: Int64, links: Int = 1, modified: Date, device: Int32,
                inode: UInt64, modifiedNanoseconds: Int64, changedNanoseconds: Int64 = 0) {
        self.path = path
        self.size = size
        self.allocated = allocated
        self.links = links
        self.modified = modified
        self.device = device
        self.inode = inode
        self.modifiedNanoseconds = modifiedNanoseconds
        self.changedNanoseconds = changedNanoseconds
    }

    init(path: String, status: FileStatus) {
        self.init(path: path, size: status.size, allocated: status.allocated, links: status.links,
                  modified: status.modifiedDate, device: status.device, inode: status.inode,
                  modifiedNanoseconds: status.modifiedNanoseconds,
                  changedNanoseconds: Int64(status.changed.tv_sec) * 1_000_000_000 + Int64(status.changed.tv_nsec))
    }

    public var name: String { Clutter.name(path) }

    /// What its print is remembered by.
    public var printKey: ImagePrintCache.Key {
        ImagePrintCache.Key(device: device, inode: inode, size: size, modified: modifiedNanoseconds)
    }

    /// Whether it's still exactly what the scan saw: the same file, the same length, and nothing about it changed.
    public var isUnchanged: Bool {
        guard let now = FileStatus.of(path), now.isFile else { return false }
        return ImageFile(path: path, status: now) == self
    }

    /// Opens it to be read, never through a link, and only if it's still what the scan saw and all of it is on this
    /// Mac: a file that's only in iCloud is never opened. Reads go round the disk cache. The handle closes the file when
    /// it goes. Nil if it can't be opened, or has changed.
    public func openForReading() -> FileHandle? {
        // Not blocking: should something have been swapped in for the file since, opening a pipe mustn't wait.
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard descriptor >= 0 else { return nil }
        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_flags & Walker.datalessFlag == 0,
              info.st_dev == device, info.st_ino == inode, Int64(info.st_size) == size,
              FileStatus(info).modifiedNanoseconds == modifiedNanoseconds else {
            close(descriptor)
            return nil
        }
        _ = fcntl(descriptor, F_NOCACHE, 1)
        return FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
    }

    /// About what moving it to the Trash and emptying the Trash would free: nothing while it has other names.
    func frees(privateSize: Int64?) -> Int64 {
        guard links <= 1 else { return 0 }
        return privateSize.map { min($0, allocated) } ?? allocated
    }
}

/// One picture's feature print and what was judged of it, with the file it was worked out from.
public struct ImagePrint: Codable, Sendable, Equatable {
    public var file: ImageFile
    public var analysis: ImageAnalysis

    public init(file: ImageFile, analysis: ImageAnalysis) {
        self.file = file
        self.analysis = analysis
    }

    public var path: String { file.path }
    public var device: Int32 { file.device }
    public var inode: UInt64 { file.inode }
    public var size: Int64 { file.size }
    public var modified: Date { file.modified }
    /// The feature print revision: only prints of the same revision can be compared.
    public var revision: Int { analysis.revision }
    /// Of length 1.
    public var vector: [Float] { analysis.vector }
    public var sharpness: Double { analysis.sharpness }
    public var faceQuality: Double? { analysis.faceQuality }
    public var aesthetics: Double? { analysis.aesthetics }
    public var isUtility: Bool? { analysis.isUtility }
    public var pixelWidth: Int { analysis.pixelWidth }
    public var pixelHeight: Int { analysis.pixelHeight }
    public var taken: Date? { analysis.taken }
}

/// The prints Similar Images has worked out, remembered by the file they belong to (its device and inode), its length
/// and last change, and the feature print revision, so a picture that hasn't changed is never read twice, and a print
/// from another revision is never compared. The Helper keeps a snapshot between scans; anything that changed simply
/// isn't found in it. Each print takes about 3 KB, so it's best loaded for a scan and let go after.
public final class ImagePrintCache: @unchecked Sendable {
    public struct Key: Codable, Sendable, Hashable {
        public var device: Int32
        public var inode: UInt64
        public var size: Int64
        /// The last change to what's in it, in nanoseconds since 1970.
        public var modified: Int64
        public var revision: Int

        public init(device: Int32, inode: UInt64, size: Int64, modified: Int64, revision: Int = ImageAnalysis.revision) {
            self.device = device
            self.inode = inode
            self.size = size
            self.modified = modified
            self.revision = revision
        }
    }

    public struct Snapshot: Codable, Sendable, Equatable {
        /// How prints are made: what's kept from another way of making them is forgotten when it's read back.
        public static let currentRecipe = 1

        public struct Entry: Codable, Sendable, Equatable {
            public var key: Key
            public var analysis: ImageAnalysis

            public init(key: Key, analysis: ImageAnalysis) {
                self.key = key
                self.analysis = analysis
            }
        }

        public var recipe: Int
        public var entries: [Entry]

        public init(recipe: Int = Snapshot.currentRecipe, entries: [Entry] = []) {
            self.recipe = recipe
            self.entries = entries
        }
    }

    /// The most it remembers. Past it, what was used longest ago is forgotten first.
    public let limit: Int
    private let lock = NSLock()
    private var analyses: [Key: (analysis: ImageAnalysis, used: Int)] = [:]
    private var uses = 0

    public init(snapshot: Snapshot = Snapshot(), limit: Int = 20_000) {
        self.limit = max(limit, 1)
        guard snapshot.recipe == Snapshot.currentRecipe else { return }
        for entry in snapshot.entries.suffix(self.limit) where entry.key.revision == entry.analysis.revision {
            uses += 1
            analyses[entry.key] = (entry.analysis, uses)
        }
    }

    public var count: Int { lock.withLock { analyses.count } }

    public func analysis(for key: Key) -> ImageAnalysis? {
        lock.withLock {
            guard let found = analyses[key] else { return nil }
            uses += 1
            analyses[key] = (found.analysis, uses)
            return found.analysis
        }
    }

    /// Remembers an analysis under its own revision, whatever `key` says.
    public func store(_ analysis: ImageAnalysis, for key: Key) {
        var key = key
        key.revision = analysis.revision
        lock.withLock {
            uses += 1
            analyses[key] = (analysis, uses)
            guard analyses.count > limit else { return }
            // Forgets the least recently used quarter at once, so this doesn't happen on every store.
            let keep = limit - limit / 4
            let byUse = analyses.sorted { $0.value.used > $1.value.used }
            analyses = Dictionary(uniqueKeysWithValues: byUse.prefix(keep).map { ($0.key, $0.value) })
        }
    }

    /// Everything it remembers, least recently used first, to keep until the next scan.
    public func snapshot() -> Snapshot {
        lock.withLock {
            Snapshot(entries: analyses.sorted { $0.value.used < $1.value.used }
                .map { Snapshot.Entry(key: $0.key, analysis: $0.value.analysis) })
        }
    }
}
