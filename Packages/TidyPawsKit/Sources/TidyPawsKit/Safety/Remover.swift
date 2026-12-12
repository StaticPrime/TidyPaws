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
        var tally = SpaceTally()
        var locked = 0, failed = 0
        var failure: Int32 = 0
        let takesFolder = request.scope == .item
        Walker(staysOnVolume: true, visitsFoldersAfter: true).walk(top.path) { item in
            if shouldStop() { return .stop }
            // Nothing on another volume, and nothing at all if the top isn't what it was a moment ago.
            guard item.device == top.device else { return .skipInside }
            if item.depth == 0, item.inode != top.inode || item.kind == .link { return .stop }
            if item.isLeaving {
                // A folder, once everything in it has been seen: it goes if that left it empty, unless the rule keeps it.
                guard item.depth > 0 || takesFolder, !item.isProtected, !item.isDataless else { return .goOn }
                if rmdir(item.path) != 0, errno != ENOTEMPTY, errno != EEXIST, errno != ENOENT {
                    failed += 1
                    failure = errno
                }
                return .goOn
            }
            if item.isProtected {
                locked += 1
                return .skipInside
            }
            // What's only in iCloud stays: deleting it here would delete it everywhere.
            if item.isDataless || item.kind == .folder { return .goOn }
            if let cutoff = request.cutoff, item.modified >= cutoff { return .goOn }
            let unshared = measuresClones && item.kind == .file && item.allocated > 0 ? Sizes.privateSize(of: item.path) : nil
            if unlink(item.path) == 0 {
                tally.add(item, privateSize: unshared)
            } else if errno != ENOENT {
                failed += 1
                failure = errno
            }
            return .goOn
        }
        outcome.freed += tally.bytes
        outcome.removedFiles += tally.files
        if locked > 0 {
            outcome.skipped.append(Skip(path: top.path, reason: "\(Self.count(locked, "locked item")) stayed."))
        }
        if failed > 0 {
            let why = failure == 0 ? "" : " (\(String(cString: strerror(failure))))"
            outcome.skipped.append(Skip(path: top.path, reason: "\(Self.count(failed, "item")) couldn’t be removed\(why)."))
        }
    }

    static func count(_ number: Int, _ noun: String) -> String { "\(number) \(noun)\(number == 1 ? "" : "s")" }
}
