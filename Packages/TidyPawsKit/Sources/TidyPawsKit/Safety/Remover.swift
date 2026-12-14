import Foundation

/// Something moved to the Trash, and where it went, so it can be put back.
public struct TrashedItem: Codable, Sendable, Equatable {
    public var original: String
    public var location: String
    public var bytes: Int64
    /// What's at `location`, so only that is ever put back.
    public var device: Int32
    public var inode: UInt64

    public init(original: String, location: String, bytes: Int64, device: Int32, inode: UInt64) {
        self.original = original
        self.location = location
        self.bytes = bytes
        self.device = device
        self.inode = inode
    }
}

/// Removes what the person chose, checking each item again first: that nothing protects it, that it's still what the
/// scan found, and that nothing newer than its rule allows goes with it. Links are never followed and other volumes
/// never entered, so nothing outside the item can go with it.
public struct Remover: Sendable {
    public var neverTouch: NeverTouch
    /// Asks APFS what each file shares with clones, so what's reported freed is what was.
    public var measuresClones: Bool
    /// Moves an item to the Trash and says where it went: FileManager's, unless a test gives its own.
    public var trash: @Sendable (URL) throws -> URL?

    public init(neverTouch: NeverTouch, measuresClones: Bool = true,
                trash: @escaping @Sendable (URL) throws -> URL? = Remover.moveToTrash) {
        self.neverTouch = neverTouch
        self.measuresClones = measuresClones
        self.trash = trash
    }

    public static func moveToTrash(_ url: URL) throws -> URL? {
        var location: NSURL?
        try FileManager.default.trashItem(at: url, resultingItemURL: &location)
        return location as URL?
    }

    public struct Request: Codable, Sendable, Equatable {
        public var path: String
        public var scope: Rule.Scope
        public var removal: Rule.Removal
        /// Only what last changed before this goes.
        public var cutoff: Date?
        /// The newest change the scan saw in it. Something going to the Trash is left for the next scan if anything in
        /// it has changed since (what's deleted is emptied file by file, as caches change all the time).
        public var modified: Date?
        /// What the scan saw there: anything else there now is left alone.
        public var device: Int32?
        public var inode: UInt64?

        public init(path: String, scope: Rule.Scope, removal: Rule.Removal, cutoff: Date? = nil, modified: Date? = nil,
                    device: Int32? = nil, inode: UInt64? = nil) {
            self.path = path
            self.scope = scope
            self.removal = removal
            self.cutoff = cutoff
            self.modified = modified
            self.device = device
            self.inode = inode
        }
    }

    public struct Outcome: Codable, Sendable, Equatable {
        /// About how much space deleting freed.
        public var freed: Int64 = 0
        public var removedFiles = 0
        public var trashed: [TrashedItem] = []
        public var skipped: [Skip] = []

        public init() {}

        public var trashedBytes: Int64 { trashed.reduce(0) { $0 + $1.bytes } }

        public mutating func add(_ other: Outcome) {
            freed += other.freed
            removedFiles += other.removedFiles
            trashed += other.trashed
            skipped += other.skipped
        }
    }

    static let goneReason = "It was already gone."
    static let changedReason = "It changed after the scan, so it was left for the next one."
    static let protectedReason = "It’s locked, or macOS protects it."
    static let cloudReason = "It’s only in iCloud, not on this Mac, so removing it would free nothing here."
    static let linkReason = "It’s a link now, not what the scan found."
    static let wholeReason = "Only whole items go to the Trash or are erased."
    static let toolReason = "Only the tool it belongs to removes it."

    public func remove(_ request: Request, shouldStop: () -> Bool = { false }) -> Outcome {
        var outcome = Outcome()
        let path = NeverTouch.canonical(request.path)
        if let reason = neverTouch.reason(for: path) {
            outcome.skipped.append(Skip(path: path, reason: reason))
            return outcome
        }
        guard let top = Walker.Item.at(path) else {
            outcome.skipped.append(Skip(path: path, reason: Self.goneReason))
            return outcome
        }
        if let reason = problem(with: top, request) {
            outcome.skipped.append(Skip(path: path, reason: reason))
            return outcome
        }
        switch request.removal {
        case .trash:
            guard request.scope == .item else {
                outcome.skipped.append(Skip(path: path, reason: Self.wholeReason))
                return outcome
            }
            moveToTrash(top, request, into: &outcome)
        case .delete:
            delete(top, request, into: &outcome, shouldStop: shouldStop)
        case .erase:
            guard request.scope == .item else {
                outcome.skipped.append(Skip(path: path, reason: Self.wholeReason))
                return outcome
            }
            delete(top, request, into: &outcome, shouldStop: shouldStop)
        case .command:
            outcome.skipped.append(Skip(path: path, reason: Self.toolReason))
        }
        return outcome
    }

    /// Why the item at the path isn't the one to remove now, if it isn't.
    private func problem(with item: Walker.Item, _ request: Request) -> String? {
        if item.kind == .link { return Self.linkReason }
        if let device = request.device, let inode = request.inode, item.device != device || item.inode != inode {
            return Self.changedReason
        }
        if item.isProtected { return Self.protectedReason }
        if item.isDataless { return Self.cloudReason }
        return nil
    }

    private func moveToTrash(_ top: Walker.Item, _ request: Request, into outcome: inout Outcome) {
        var tally = SpaceTally()
        Walker().walk(top.path) { item in
            if item.kind != .folder { measuresClones ? tally.addMeasuring(item) : tally.add(item) }
            return .goOn
        }
        if let newest = tally.newest {
            let tooNew = request.cutoff.map { newest >= $0 } ?? false
            // Dates go through JSON on their way here, so a second's difference is no change.
            let changed = request.modified.map { newest.timeIntervalSince($0) > 1 } ?? false
            if tooNew || changed {
                outcome.skipped.append(Skip(path: top.path, reason: Self.changedReason))
                return
            }
        }
        do {
            let location = try trash(URL(fileURLWithPath: top.path))
            let landed = location.flatMap { Walker.Item.at($0.path) }
            outcome.trashed.append(TrashedItem(original: top.path, location: location?.path ?? "", bytes: tally.bytes,
                                               device: landed?.device ?? 0, inode: landed?.inode ?? 0))
        } catch {
            outcome.skipped.append(Skip(path: top.path, reason: error.localizedDescription))
        }
    }

    /// Deletes the item, or what's in it, one file at a time, from the deepest up.
    private func delete(_ top: Walker.Item, _ request: Request, into outcome: inout Outcome, shouldStop: () -> Bool) {
        var deletion = Deletion(top: top, cutoff: request.cutoff, measuresClones: measuresClones)
        // Opened for search only: like removing by path, it needs no permission to list the folder the item is in.
        let parent = open((top.path as NSString).deletingLastPathComponent, O_SEARCH | O_CLOEXEC)
        if parent >= 0 {
            _ = deletion.visit((top.path as NSString).lastPathComponent, in: parent, path: top.path, depth: 0,
                               takesFolder: request.scope == .item, shouldStop: shouldStop)
            close(parent)
        } else if errno != ENOENT {
            deletion.fail(errno)
        }
        outcome.freed += deletion.tally.bytes
        outcome.removedFiles += deletion.tally.files
        if deletion.locked > 0 {
            outcome.skipped.append(Skip(path: top.path, reason: "\(Self.count(deletion.locked, "locked item")) stayed."))
        }
        if deletion.failed > 0 {
            let why = deletion.failure == 0 ? "" : " (\(String(cString: strerror(deletion.failure))))"
            outcome.skipped.append(Skip(path: top.path,
                                        reason: "\(Self.count(deletion.failed, "item")) couldn’t be removed\(why)."))
        }
    }

    static func count(_ number: Int, _ noun: String) -> String { "\(number) \(noun)\(number == 1 ? "" : "s")" }
}

/// One deletion, folder by folder. Each folder is opened from the one it's in, never through a link, and checked to be
/// the folder just looked at; each name is removed from the folder that was opened. So nothing is reached by its full
/// path, and swapping a folder for a link partway through, as someone racing a clean-up run as root might, can't send
/// a removal anywhere else.
private struct Deletion {
    let top: Walker.Item
    let cutoff: Date?
    let measuresClones: Bool
    var tally = SpaceTally()
    var locked = 0
    var failed = 0
    var failure: Int32 = 0

    mutating func fail(_ error: Int32) {
        failed += 1
        failure = error
    }

    /// Deletes what's named `name` in `folder`, and everything in it. False once it should stop altogether.
    mutating func visit(_ name: String, in folder: Int32, path: String, depth: Int, takesFolder: Bool,
                        shouldStop: () -> Bool) -> Bool {
        if shouldStop() { return false }
        var info = stat()
        guard fstatat(folder, name, &info, AT_SYMLINK_NOFOLLOW) == 0 else {
            if errno != ENOENT { fail(errno) }
            return true
        }
        let item = Walker.Item(path: path, info: info, depth: depth)
        // Nothing on another volume, and nothing at all if the top isn't what it was a moment ago.
        guard item.device == top.device else { return true }
        if depth == 0, item.inode != top.inode || item.kind == .link { return false }
        if item.isProtected {
            locked += 1
            return true
        }
        // What's only in iCloud stays: deleting it here would delete it everywhere.
        if item.isDataless { return true }
        if item.kind == .folder {
            return empty(item, named: name, in: folder, takesFolder: depth > 0 || takesFolder, shouldStop: shouldStop)
        }
        if let cutoff, item.modified >= cutoff { return true }
        let unshared = measuresClones && item.kind == .file && item.allocated > 0
            ? Sizes.privateSize(named: name, in: folder) : nil
        // A link goes itself: unlinkat never follows one.
        if unlinkat(folder, name, 0) == 0 {
            tally.add(item, privateSize: unshared)
        } else if errno != ENOENT {
            fail(errno)
        }
        return true
    }

    /// Deletes what's in a folder, then the folder if that left it empty and it's to go.
    private mutating func empty(_ item: Walker.Item, named name: String, in folder: Int32, takesFolder: Bool,
                                shouldStop: () -> Bool) -> Bool {
        let inside = openat(folder, name, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard inside >= 0 else {
            if errno != ENOENT { fail(errno) }
            return true
        }
        var opened = stat()
        // Something else put in its place since it was looked at is left alone.
        guard fstat(inside, &opened) == 0, opened.st_dev == item.device, opened.st_ino == item.inode else {
            close(inside)
            return true
        }
        guard let children = Self.names(in: inside) else {
            fail(errno)
            close(inside)
            return true
        }
        for child in children {
            guard visit(child, in: inside, path: item.path + "/" + child, depth: item.depth + 1, takesFolder: true,
                        shouldStop: shouldStop) else {
                close(inside)
                return false
            }
        }
        close(inside)
        guard takesFolder else { return true }
        if unlinkat(folder, name, AT_REMOVEDIR) != 0, errno != ENOTEMPTY, errno != EEXIST, errno != ENOENT {
            fail(errno)
        }
        return true
    }

    /// The names in an open folder, read whole before any of them goes; nil if it can't be read.
    private static func names(in folder: Int32) -> [String]? {
        let copy = dup(folder)
        guard copy >= 0 else { return nil }
        guard let stream = fdopendir(copy) else {
            let error = errno
            close(copy)
            errno = error
            return nil
        }
        defer { closedir(stream) }
        var names: [String] = []
        while let entry = readdir(stream) {
            let name = withUnsafeBytes(of: entry.pointee.d_name) { raw in
                String(decoding: raw.prefix(Int(entry.pointee.d_namlen)), as: UTF8.self)
            }
            if name != ".", name != ".." { names.append(name) }
        }
        return names
    }
}
