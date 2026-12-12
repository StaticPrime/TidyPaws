import Foundation

/// One large file, or one package (an app, a Photos library…) taken as a single item.
public struct LargeFile: Codable, Sendable, Equatable, Identifiable {
    public var path: String
    /// The space it takes on disk: all of a package's files, each hard-linked file once.
    public var allocated: Int64
    /// What only it holds, by APFS's count: a copy made in Finder shares its blocks with the original, so removing
    /// either frees next to nothing. Nil where the volume can't say, or where it wasn't asked.
    public var privateSize: Int64?
    /// How many files: 1, unless it's a package.
    public var files: Int
    /// Other names the same file has (hard links): removing this one frees nothing while they're there.
    public var links: Int
    public var kind: FileKind
    public var isPackage: Bool
    /// When it was made, as the disk records it.
    public var created: Date?
    /// Its last change: for a package, the newest change to anything in it.
    public var modified: Date
    /// When it was last opened, if macOS noted it.
    public var lastOpened: Date?
    public var opened: LastOpened
    public var device: Int32
    public var inode: UInt64

    public init(path: String, allocated: Int64, privateSize: Int64?, files: Int, links: Int, kind: FileKind,
                isPackage: Bool, created: Date?, modified: Date, lastOpened: Date?, opened: LastOpened, device: Int32,
                inode: UInt64) {
        self.path = path
        self.allocated = allocated
        self.privateSize = privateSize
        self.files = files
        self.links = links
        self.kind = kind
        self.isPackage = isPackage
        self.created = created
        self.modified = modified
        self.lastOpened = lastOpened
        self.opened = opened
        self.device = device
        self.inode = inode
    }

    public var id: String { path }
    public var name: String { Clutter.name(path) }
    public var size: SizeBucket { SizeBucket(bytes: allocated) }

    /// About what moving it to the Trash and emptying the Trash would free.
    public var frees: Int64 {
        guard links <= 1 else { return 0 }
        return privateSize.map { min($0, allocated) } ?? allocated
    }

    /// What the Helper hands the Remover once the person has chosen it: the whole item, to the Trash, and only if
    /// it's still what the scan found.
    public var trashRequest: Remover.Request {
        Remover.Request(path: path, scope: .item, removal: .trash, modified: modified, device: device, inode: inode)
    }
}

/// What a Large & Old Files scan found.
public struct LargeFilesScan: Codable, Sendable, Equatable {
    /// The folder looked in.
    public var root: String
    /// The smallest size looked for.
    public var minimumSize: Int64
    public var scannedAt: Date
    /// Biggest first.
    public var items: [LargeFile]
    /// Folders that couldn't be looked in: usually Full Disk Access is missing.
    public var unreadable: [String]
    /// Set when the scan was stopped before it was through.
    public var isPartial: Bool

    public init(root: String, minimumSize: Int64, scannedAt: Date, items: [LargeFile], unreadable: [String] = [],
                isPartial: Bool = false) {
        self.root = root
        self.minimumSize = minimumSize
        self.scannedAt = scannedAt
        self.items = items
        self.unreadable = unreadable
        self.isPartial = isPartial
    }

    public var bytes: Int64 { items.reduce(0) { $0 + $1.frees } }
}

/// Finds the biggest things in a folder (the home folder, unless the person picks another folder or a drive) and
/// sorts them by kind, by size and by when they were last opened, so the person can decide what they no longer need.
/// It only looks: nothing is opened or changed, nothing that's only in iCloud is downloaded, and the insides of apps,
/// libraries and Git repositories are never picked apart.
public struct LargeFilesScanner: Sendable {
    public static let defaultMinimumSize: Int64 = 50 * Clutter.megabyte

    public var neverTouch: NeverTouch
    /// Nothing smaller than this is offered: 50 MB unless the person chose otherwise.
    public var minimumSize: Int64
    public var dates: FileDates
    /// Asks APFS what each item shares with clones, so what's offered is what removing it frees.
    public var measuresClones: Bool
    /// What the person told TidyPaws to leave out.
    public var isIgnored: @Sendable (String) -> Bool

    public init(neverTouch: NeverTouch, minimumSize: Int64 = LargeFilesScanner.defaultMinimumSize,
                dates: FileDates = FileDates(), measuresClones: Bool = true,
                isIgnored: @escaping @Sendable (String) -> Bool = { _ in false }) {
        self.neverTouch = neverTouch
        self.minimumSize = minimumSize
        self.dates = dates
        self.measuresClones = measuresClones
        self.isIgnored = isIgnored
    }

    /// Looks through `root` (the home folder when nil) without leaving its volume, a few folders at a time.
    /// `progress` hears each folder as it's looked in, with the total found so far, one at a time though from the
    /// walk's threads.
    public func scan(_ root: String? = nil, now: Date = Date(),
                     progress: @escaping @Sendable (String, Int64) -> Void = { _, _ in },
                     shouldStop: @escaping @Sendable () -> Bool = { false }) -> LargeFilesScan {
        let root = NeverTouch.canonical(root ?? neverTouch.home)
        let found = Found()
        let finished = ParallelWalker().walk(root, unreadable: { path in found.withLock { $0.unreadable.append(path) } },
                                             shouldStop: shouldStop) { item in
            switch item.kind {
            case .folder:
                guard item.depth > 0 else { return .goOn }
                if Clutter.leavesOut(item.path, home: neverTouch.home) || item.isDataless
                    || neverTouch.protectsEverything(in: item.path) || isIgnored(item.path) { return .skipInside }
                guard Clutter.isPackage(item.path) else {
                    found.withLock { progress(item.path, $0.total) }
                    return .goOn
                }
                guard found.withLock({ $0.seen.insert(FileID(item)).inserted }),
                      let package = package(item, now: now, shouldStop: shouldStop) else { return .skipInside }
                found.withLock {
                    $0.total += package.frees
                    $0.items.append(package)
                }
                return .skipInside
            case .file:
                guard item.allocated >= minimumSize, !item.isDataless, !item.isProtected,
                      !Clutter.leavesOut(item.path, home: neverTouch.home),
                      neverTouch.reason(for: item.path) == nil, !isIgnored(item.path),
                      found.withLock({ $0.seen.insert(FileID(item)).inserted }) else { return .goOn }
                let file = file(item, now: now)
                found.withLock {
                    $0.total += file.frees
                    $0.items.append(file)
                }
                return .goOn
            case .link, .other:
                return .goOn
            }
        }
        return found.withLock { found in
            LargeFilesScan(root: root, minimumSize: minimumSize, scannedAt: now,
                           items: found.items.sorted { ($0.allocated, $1.path) > ($1.allocated, $0.path) },
                           unreadable: Array(Set(found.unreadable)).sorted(), isPartial: !finished)
        }
    }

    /// What the walk's threads have found so far.
    final class Found: @unchecked Sendable {
        struct State {
            var items: [LargeFile] = []
            var seen: Set<FileID> = []
            var unreadable: [String] = []
            var total: Int64 = 0
        }

        private let lock = NSLock()
        private var state = State()

        func withLock<T>(_ body: (inout State) -> T) -> T {
            lock.lock()
            defer { lock.unlock() }
            return body(&state)
        }
    }

    func file(_ item: Walker.Item, now: Date) -> LargeFile {
        let status = FileStatus.of(item.path)
        let lastOpened = dates.lastOpened(item.path)
        return LargeFile(path: item.path, allocated: item.allocated,
                         privateSize: measuresClones ? Sizes.privateSize(of: item.path) : nil, files: 1,
                         links: item.links, kind: FileKind.of(item.path), isPackage: false,
                         created: status?.createdDate, modified: item.modified, lastOpened: lastOpened,
                         opened: LastOpened(lastOpened, now: now), device: item.device, inode: item.inode)
    }

    /// A package, measured whole; nil when it's smaller than what's looked for, or mustn't be offered.
    func package(_ top: Walker.Item, now: Date, shouldStop: () -> Bool) -> LargeFile? {
        guard !top.isProtected, neverTouch.reason(for: top.path) == nil else { return nil }
        var plain = SpaceTally()
        Walker().walk(top.path) { item in
            if shouldStop() { return .stop }
            if item.kind != .folder { plain.add(item) }
            return .goOn
        }
        guard plain.files > 0, plain.bytes >= minimumSize else { return nil }
        var unshared: Int64?
        if measuresClones {
            // A second look, only at what's big enough to offer: what each file shares with clones.
            var measured = SpaceTally()
            Walker().walk(top.path) { item in
                if item.kind != .folder { measured.addMeasuring(item) }
                return .goOn
            }
            unshared = measured.bytes
        }
        let status = FileStatus.of(top.path)
        let lastOpened = dates.lastOpened(top.path)
        return LargeFile(path: top.path, allocated: plain.bytes, privateSize: unshared, files: plain.files, links: 1,
                         kind: FileKind.of(top.path), isPackage: true, created: status?.createdDate,
                         modified: max(plain.newest ?? top.modified, top.modified), lastOpened: lastOpened,
                         opened: LastOpened(lastOpened, now: now), device: top.device, inode: top.inode)
    }
}

/// A file as the disk knows it, whatever it's called: hard links share one.
struct FileID: Hashable, Sendable {
    let device: Int32
    let inode: UInt64

    init(device: Int32, inode: UInt64) {
        self.device = device
        self.inode = inode
    }

    init(_ item: Walker.Item) { self.init(device: item.device, inode: item.inode) }
}
