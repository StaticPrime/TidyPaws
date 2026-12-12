import Foundation

/// One copy among duplicates.
public struct DuplicateFile: Codable, Sendable, Equatable, Identifiable {
    public var path: String
    /// Its length in bytes, the same for every copy.
    public var size: Int64
    /// The space it takes on disk.
    public var allocated: Int64
    /// What only it holds, by APFS's count; nil where the volume can't say.
    public var privateSize: Int64?
    /// The same for copies that are pure clones of each other, sharing all their blocks.
    public var cloneID: UInt64?
    /// Its other names here (hard links). They're the same file, not copies, so they count as this one.
    public var otherLinks: [String]
    /// How many names it has on its volume, here or not.
    public var links: Int
    public var created: Date?
    public var modified: Date
    /// When it arrived in its folder; copying a file there resets this, so the oldest is usually the original.
    public var added: Date?
    public var device: Int32
    public var inode: UInt64

    public init(path: String, size: Int64, allocated: Int64, privateSize: Int64?, cloneID: UInt64?,
                otherLinks: [String] = [], links: Int = 1, created: Date?, modified: Date, added: Date?, device: Int32,
                inode: UInt64) {
        self.path = path
        self.size = size
        self.allocated = allocated
        self.privateSize = privateSize
        self.cloneID = cloneID
        self.otherLinks = otherLinks
        self.links = links
        self.created = created
        self.modified = modified
        self.added = added
        self.device = device
        self.inode = inode
    }

    public var id: String { path }
    public var name: String { Clutter.name(path) }

    /// About what moving it to the Trash and emptying the Trash would free.
    public var frees: Int64 {
        guard links <= 1 else { return 0 }
        return privateSize.map { min($0, allocated) } ?? allocated
    }

    /// Removing it frees nothing: it's a clone whose blocks another file shares, or it has other names (hard links)
    /// that keep it. Moving it to the Trash still tidies it away.
    public var freesNothing: Bool { frees < Int64(ContentHash.edge) }

    /// When it arrived, as best the disk knows: the date it was added, else made, else last changed.
    var arrived: Date { added ?? created ?? modified }

    public var trashRequest: Remover.Request {
        Remover.Request(path: path, scope: .item, removal: .trash, modified: modified, device: device, inode: inode)
    }
}

/// Files with exactly the same bytes.
public struct DuplicateGroup: Codable, Sendable, Equatable, Identifiable {
    /// The SHA-256 of what's in them, in hex.
    public var id: String
    /// Each copy's length in bytes.
    public var size: Int64
    /// By path.
    public var files: [DuplicateFile]

    public init(id: String, size: Int64, files: [DuplicateFile]) {
        self.id = id
        self.size = size
        self.files = files
    }

    public func file(_ path: String) -> DuplicateFile? { files.first { $0.path == path } }

    /// Whether removing `paths` leaves at least one copy: TidyPaws never removes every copy of anything.
    public func keepsACopy(removing paths: Set<String>) -> Bool {
        files.contains { !paths.contains($0.path) }
    }

    /// About what keeping only `kept` would free.
    public func frees(keeping kept: String) -> Int64 {
        files.filter { $0.path != kept }.reduce(0) { $0 + $1.frees }
    }

    /// What the Helper hands the Remover for the copies the person chose: nothing at all if they chose every copy.
    public func trashRequests(removing paths: Set<String>) -> [Remover.Request] {
        guard keepsACopy(removing: paths) else { return [] }
        return files.filter { paths.contains($0.path) }.map(\.trashRequest)
    }
}

/// What a Duplicates scan found.
public struct DuplicatesScan: Codable, Sendable, Equatable {
    /// The folders looked in.
    public var roots: [String]
    /// The smallest file looked at.
    public var minimumSize: Int64
    public var scannedAt: Date
    /// Most space to gain first.
    public var groups: [DuplicateGroup]
    /// Folders that couldn't be looked in: usually Full Disk Access is missing.
    public var unreadable: [String]
    /// Set when the scan was stopped before it was through.
    public var isPartial: Bool
    /// How many files were read through to work out their SHA-256: those the cache didn't already know.
    public var filesRead: Int

    public init(roots: [String], minimumSize: Int64, scannedAt: Date, groups: [DuplicateGroup], unreadable: [String] = [],
                isPartial: Bool = false, filesRead: Int = 0) {
        self.roots = roots
        self.minimumSize = minimumSize
        self.scannedAt = scannedAt
        self.groups = groups
        self.unreadable = unreadable
        self.isPartial = isPartial
        self.filesRead = filesRead
    }
}

/// Finds files with exactly the same bytes, reading as little as it can: only files whose length another shares are
/// looked at, only those whose first and last 4 KB match too are read through, and a file whose SHA-256 is remembered
/// isn't read again. Hard links are one file, not copies. Packages, Photos libraries and Git repositories are never
/// looked inside, and nothing that's only in iCloud is read.
public struct DuplicateFinder: Sendable {
    public static let defaultMinimumSize: Int64 = 100 * Clutter.kilobyte

    public var neverTouch: NeverTouch
    /// Smaller files are left out: 100 KB unless the person chose otherwise. So are files that take less than this on
    /// disk (compressed or sparse ones), as removing them would free less.
    public var minimumSize: Int64
    public var cache: HashCache
    public var dates: FileDates
    /// What the person told TidyPaws to leave out.
    public var isIgnored: @Sendable (String) -> Bool

    public init(neverTouch: NeverTouch, minimumSize: Int64 = DuplicateFinder.defaultMinimumSize,
                cache: HashCache = HashCache(), dates: FileDates = FileDates(),
                isIgnored: @escaping @Sendable (String) -> Bool = { _ in false }) {
        self.neverTouch = neverTouch
        self.minimumSize = minimumSize
        self.cache = cache
        self.dates = dates
        self.isIgnored = isIgnored
    }

    struct Candidate {
        let path: String
        var otherLinks: [String] = []
        let status: FileStatus
    }

    /// Looks through `roots` (the home folder when empty), each without leaving its volume. `progress` hears each
    /// folder and each file read, with how much the duplicates found so far would free.
    public func scan(_ roots: [String] = [], now: Date = Date(), progress: (String, Int64) -> Void = { _, _ in },
                     shouldStop: () -> Bool = { false }) -> DuplicatesScan {
        let roots = (roots.isEmpty ? [neverTouch.home] : roots).map(NeverTouch.canonical)
        var unreadable: [String] = []
        var stopped = false
        var filesRead = 0

        // Every file big enough, once however many names it has.
        var candidates: [FileID: Candidate] = [:]
        var order: [FileID] = []
        for root in roots where !stopped {
            Walker().walk(root, unreadable: { unreadable.append($0) }) { item in
                if shouldStop() {
                    stopped = true
                    return .stop
                }
                switch item.kind {
                case .folder:
                    guard item.depth > 0 else { return .goOn }
                    if Clutter.leavesOut(item.path, home: neverTouch.home) || item.isDataless
                        || Clutter.isPackage(item.path) || Clutter.isProject(item.path)
                        || neverTouch.protectsEverything(in: item.path)
                        || isIgnored(item.path) { return .skipInside }
                    progress(item.path, 0)
                    return .goOn
                case .file:
                    guard item.allocated >= minimumSize, item.allocated > 0, !item.isDataless,
                          !Clutter.leavesOut(item.path, home: neverTouch.home),
                          neverTouch.reason(for: item.path) == nil, !isIgnored(item.path) else { return .goOn }
                    let id = FileID(item)
                    if candidates[id] != nil {
                        if candidates[id]!.path != item.path, !candidates[id]!.otherLinks.contains(item.path) {
                            candidates[id]!.otherLinks.append(item.path)
                        }
                        return .goOn
                    }
                    guard let status = FileStatus.of(item.path), status.isFile, status.size >= minimumSize else {
                        return .goOn
                    }
                    candidates[id] = Candidate(path: item.path, status: status)
                    order.append(id)
                    return .goOn
                case .link, .other:
                    return .goOn
                }
            }
        }

        // Only files whose length another shares can have a copy.
        var bySize: [Int64: [Candidate]] = [:]
        for id in order { if let candidate = candidates[id] { bySize[candidate.status.size, default: []].append(candidate) } }
        var groups: [DuplicateGroup] = []
        var found: Int64 = 0
        sizes: for (size, sameSize) in bySize.sorted(by: { $0.key > $1.key }) where sameSize.count > 1 {
            // Then those whose first and last 4 KB match.
            var byEdges: [Data: [Candidate]] = [:]
            for candidate in sameSize {
                if shouldStop() {
                    stopped = true
                    break sizes
                }
                if let digest = ContentHash.edges(of: candidate.path) { byEdges[digest, default: []].append(candidate) }
            }
            // Then those whose every byte hashes the same.
            for sameEdges in byEdges.values where sameEdges.count > 1 {
                var byHash: [Data: [Candidate]] = [:]
                for candidate in sameEdges {
                    if shouldStop() {
                        stopped = true
                        break sizes
                    }
                    progress(candidate.path, found)
                    guard let digest = fullHash(candidate, read: &filesRead, shouldStop: shouldStop) else { continue }
                    byHash[digest, default: []].append(candidate)
                }
                for (digest, copies) in byHash where copies.count > 1 {
                    let group = DuplicateGroup(id: ContentHash.hex(digest), size: size,
                                               files: copies.map(describe).sorted { $0.path < $1.path })
                    found += group.files.dropFirst().reduce(0) { $0 + $1.frees }
                    groups.append(group)
                }
            }
        }
        groups.sort { ($0.size * Int64($0.files.count - 1), $1.id) > ($1.size * Int64($1.files.count - 1), $0.id) }
        return DuplicatesScan(roots: roots, minimumSize: minimumSize, scannedAt: now, groups: groups,
                              unreadable: Array(Set(unreadable)).sorted(), isPartial: stopped, filesRead: filesRead)
    }

    /// The SHA-256 of a candidate: remembered, or read through and then remembered.
    func fullHash(_ candidate: Candidate, read: inout Int, shouldStop: () -> Bool) -> Data? {
        let status = candidate.status
        let key = HashCache.Key(device: status.device, inode: status.inode, size: status.size,
                                modified: status.modifiedNanoseconds)
        if let known = cache.digest(for: key) { return known }
        guard let digest = ContentHash.sha256(of: candidate.path, shouldStop: shouldStop) else { return nil }
        read += 1
        // Remembered only if the file didn't change while it was read.
        if let after = FileStatus.of(candidate.path), after.isUnchanged(since: status) { cache.store(digest, for: key) }
        return digest
    }

    func describe(_ candidate: Candidate) -> DuplicateFile {
        let status = candidate.status
        let clone = CloneInfo.of(candidate.path)
        return DuplicateFile(path: candidate.path, size: status.size, allocated: status.allocated,
                             privateSize: clone?.privateSize, cloneID: clone?.cloneID,
                             otherLinks: candidate.otherLinks.sorted(), links: status.links, created: status.createdDate,
                             modified: status.modifiedDate, added: dates.added(candidate.path), device: status.device,
                             inode: status.inode)
    }

    /// Why the copy at `path` shouldn't go now, if it shouldn't: checked just before it's moved to the Trash. The copy
    /// that stays has to be there, a different file, and still hold exactly the same bytes, compared byte for byte.
    public static func reasonToKeep(_ path: String, keeping kept: String) -> String? {
        guard let copy = FileStatus.of(path), copy.isFile else { return Remover.goneReason }
        guard let other = FileStatus.of(kept), other.isFile else { return keptGoneReason }
        if copy.device == other.device, copy.inode == other.inode { return sameFileReason }
        if copy.isDataless || other.isDataless { return Remover.cloudReason }
        guard verifyIdentical(path, kept) else { return differentReason }
        return nil
    }

    /// Whether two files hold exactly the same bytes, compared byte for byte.
    public static func verifyIdentical(_ first: String, _ second: String) -> Bool {
        ContentHash.identical(first, second)
    }

    static let keptGoneReason = "The copy you’re keeping isn’t there any more, so this one stayed."
    static let sameFileReason = "It’s the same file as the one you’re keeping, under another name."
    static let differentReason = "It’s no longer the same as the copy you’re keeping, so it stayed."
}
