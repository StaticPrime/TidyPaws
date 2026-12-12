import Foundation

/// How a Space Map walk is going.
public struct SpaceWalkProgress: Codable, Sendable, Equatable {
    /// The folder read last.
    public var current: String
    /// Bytes on this Mac found so far.
    public var bytes: Int64
    /// Files found so far.
    public var items: Int
    /// Folders read so far.
    public var folders: Int
    /// Folders it couldn't look inside so far.
    public var unreadable: Int

    public init(current: String, bytes: Int64, items: Int, folders: Int, unreadable: Int) {
        self.current = current
        self.bytes = bytes
        self.items = items
        self.folders = folders
        self.unreadable = unreadable
    }
}

/// Walks a volume or a folder for Space Map and builds a `SizeTree` of what takes the space. It counts space the way the
/// disk does: what each file really holds (a sparse disk image only what's written), each file once however many hard
/// links it has, and what's only in the cloud apart, since it takes no space here. It never leaves the volume it
/// started on, and it only ever opens folders, never files, so nothing is downloaded.
///
/// A few workers read folders side by side, each holding one folder open at a time, as most of the time goes on waiting
/// for the disk. A folder that takes longer than `directoryTimeout` to read is left out and named, so a network volume
/// that hangs or loops can't hold up the rest.
public struct SpaceWalker: Sendable {
    /// How many folders are read at once. 1 reads them in turn, on the calling thread.
    public var workers: Int
    /// How long one folder may take to read before it's left out.
    public var directoryTimeout: TimeInterval
    /// What marks items as protected. Nil marks nothing. Folders and packages are asked about as they're read, so
    /// that everything in a protected place is marked without asking again; files are asked about when a level is
    /// shown, as asking for each of a million files would add half a minute to every walk.
    public var neverTouch: NeverTouch?
    /// Reads one folder: the disk itself, unless a test gives another.
    var reader: @Sendable (_ path: String, _ timeout: TimeInterval, _ shouldStop: () -> Bool) -> DirectoryReader.Listing
    /// `lstat` of where the walk starts: the disk itself, unless a test gives another.
    var inspect: @Sendable (_ path: String) -> DirectoryReader.Entry?
    /// How often progress is reported, at most.
    var progressInterval: TimeInterval = 0.25

    /// Folders that Finder shows as one item, such as apps and photo libraries, by their extension. Space Map shows
    /// them whole too: their size counts, but what's in them isn't kept.
    public static let packageExtensions: Set<String> = [
        "app", "appex", "bundle", "framework", "plugin", "kext", "xpc", "prefpane", "saver", "qlgenerator", "mdimporter",
        "component", "vst", "vst3", "aaxplugin", "photoslibrary", "photolibrary", "migratedphotolibrary", "musiclibrary",
        "tvlibrary", "aplibrary", "imovielibrary", "theater", "fcpbundle", "logicx", "band", "xcodeproj", "xcworkspace",
        "playground", "xcarchive", "pages", "numbers", "key", "rtfd", "sparsebundle", "pkg", "mpkg", "wdgt", "scptd",
        "workflow", "action", "dsym", "xcresult",
    ]

    public init(workers: Int = 4, directoryTimeout: TimeInterval = 30, neverTouch: NeverTouch? = NeverTouch()) {
        self.workers = workers
        self.directoryTimeout = directoryTimeout
        self.neverTouch = neverTouch
        let reader = DirectoryReader()
        self.reader = { path, timeout, shouldStop in reader.read(path, timeout: timeout, shouldStop: shouldStop) }
        self.inspect = { path in
            var info = stat()
            guard lstat(path, &info) == 0 else { return nil }
            return DirectoryReader.Entry(name: (path as NSString).lastPathComponent, info: info)
        }
    }

    /// Walks everything under `root` and returns what it found. It takes as long as the disk does, so call it away from
    /// the main thread. `progress` hears how it's going from the workers' threads, a few times a second and once at
    /// the end; `shouldStop` is asked between folders and between batches within one, and when it answers true the
    /// tree is returned as far as it got, marked partial.
    public func sizeTree(of root: String, progress: @escaping @Sendable (SpaceWalkProgress) -> Void = { _ in },
                         shouldStop: @escaping @Sendable () -> Bool = { false }) -> SizeTree {
        let rootPath = SizeTree.trimmed(root)
        let rootName = rootPath == "/" ? "/" : (rootPath as NSString).lastPathComponent
        let state = WalkState(rootPath: rootPath, rootName: rootName, neverTouch: neverTouch, interval: progressInterval)

        guard let top = inspect(rootPath) else {
            state.nodes[0].flags.insert(.unreadable)
            state.unreadable.append(rootPath)
            return state.tree(stopped: false)
        }
        var protectsAll = false
        if let reason = neverTouch?.reason(for: rootPath) {
            state.nodes[0].flags.insert(.protected)
            protectsAll = reason != NeverTouch.folderReason
        }
        if top.kind != .folder {
            state.nodes[0].kind = .file
            state.nodes[0].items = 1
            if top.isDataless {
                state.nodes[0].cloud = top.logical
                state.nodes[0].flags.insert(.inCloud)
            } else {
                state.nodes[0].size = top.allocated
            }
            return state.tree(stopped: false)
        }
        // Opening a folder that's only in the cloud would download its list of contents.
        if top.isDataless {
            state.nodes[0].flags.insert(.inCloud)
            return state.tree(stopped: false)
        }

        // `/` and the data volume mounted at /System/Volumes/Data are one volume to people, joined by firmlinks such as
        // /Users and /Applications. The walk takes both, and leaves out /System/Volumes/Data itself, which would
        // count everything a second time.
        var devices: Set<Int32> = [top.device]
        if rootPath == "/", let data = inspect(Walker.dataVolume) { devices.insert(data.device) }
        let inData = rootPath == Walker.dataVolume || rootPath.hasPrefix(Walker.dataVolume + "/")
        let plan = Plan(devices: devices, skipped: inData ? [] : [Walker.dataVolume], neverTouch: neverTouch)

        state.add(WalkState.Job(path: rootPath, target: 0, keeps: true, protectsAll: protectsAll))
        let count = max(1, workers)
        if count == 1 {
            work(state, plan: plan, progress: progress, shouldStop: shouldStop)
        } else {
            DispatchQueue.concurrentPerform(iterations: count) { _ in
                work(state, plan: plan, progress: progress, shouldStop: shouldStop)
            }
        }
        let tree = state.tree(stopped: state.isStopped)
        progress(SpaceWalkProgress(current: rootPath, bytes: tree.bytes, items: tree.items, folders: state.folders,
                                   unreadable: tree.unreadable.count))
        return tree
    }

    /// What every worker goes by.
    struct Plan: Sendable {
        var devices: Set<Int32>
        var skipped: Set<String>
        var neverTouch: NeverTouch?
    }

    /// One worker: reads folders until there are none left or the walk is stopped.
    private func work(_ state: WalkState, plan: Plan, progress: @Sendable (SpaceWalkProgress) -> Void,
                      shouldStop: () -> Bool) {
        // Whatever else this thread is asked, while it walks it never downloads what's only in the cloud: macOS answers
        // EDEADLK instead.
        let policy = Int32(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES)
        let before = getiopolicy_np(policy, IOPOL_SCOPE_THREAD)
        setiopolicy_np(policy, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
        defer { if before >= 0 { setiopolicy_np(policy, IOPOL_SCOPE_THREAD, before) } }

        while true {
            if shouldStop() { state.stop() }
            guard let job = state.next() else { return }
            let listing = reader(job.path, directoryTimeout) { state.isStopped || shouldStop() }
            let batch = prepare(job, listing, plan: plan)
            if let report = state.commit(job, batch) {
                progress(report)
                state.reported()
            }
        }
    }

    /// What one folder holds, made ready to go into the tree. The slow part, asking the never-touch list about each
    /// folder, happens here, while other workers can still add to the tree.
    func prepare(_ job: WalkState.Job, _ listing: DirectoryReader.Listing, plan: Plan) -> WalkState.Batch {
        var batch = WalkState.Batch()
        switch listing.outcome {
        case .complete: break
        case .unreadable(let error):
            if error == EDEADLK { batch.isInCloud = true } else { batch.isUnreadable = true }
        case .timedOut: batch.isUnreadable = true
        case .stopped:
            batch.isStopped = true
            return batch
        }
        let opened = listing.outcome == .complete || !listing.entries.isEmpty
        if opened, !plan.devices.contains(listing.device) {
            batch.isElsewhere = true
            return batch
        }

        for entry in listing.entries {
            let isFolder = entry.kind == .folder
            var folderPath = ""
            if isFolder {
                if entry.isMountPoint || !plan.devices.contains(entry.device) { continue }
                folderPath = SizeTree.join(job.path, entry.name)
                if plan.skipped.contains(folderPath) { continue }
            }

            // Inside a package nothing is kept: it's only added up.
            guard job.keeps else {
                if isFolder {
                    if !entry.isDataless {
                        batch.visits.append(.init(child: nil, path: folderPath, keeps: false, protectsAll: job.protectsAll))
                    }
                } else if entry.isDataless {
                    batch.items += 1
                    batch.cloud += entry.logical
                } else {
                    batch.items += 1
                    if entry.kind == .file, entry.links > 1 {
                        batch.links.append((WalkState.FileKey(device: listing.device, inode: entry.inode), entry.allocated))
                    } else {
                        batch.bytes += entry.allocated
                    }
                }
                continue
            }

            let kind: SizeTree.Kind = !isFolder ? .file : Self.isPackage(entry.name) ? .package : .folder
            var child = WalkState.Child(name: entry.name, kind: kind)
            var protectsAll = job.protectsAll
            if job.protectsAll {
                child.flags.insert(.protected)
            } else if isFolder, let neverTouch = plan.neverTouch, let reason = neverTouch.reason(for: folderPath) {
                child.flags.insert(.protected)
                protectsAll = reason != NeverTouch.folderReason
            }
            if entry.isDataless {
                child.flags.insert(.inCloud)
                if !isFolder {
                    child.cloud = entry.logical
                    child.items = 1
                }
            } else if isFolder {
                batch.visits.append(.init(child: batch.children.count, path: folderPath, keeps: kind == .folder,
                                          protectsAll: protectsAll))
            } else {
                child.size = entry.allocated
                child.items = 1
                if entry.kind == .file, entry.links > 1 {
                    child.link = WalkState.FileKey(device: listing.device, inode: entry.inode)
                }
            }
            batch.children.append(child)
        }
        return batch
    }

    /// Whether a folder called `name` is a package. A folder named after an app's bundle ID, such as
    /// "com.apple.iWork.Pages" in Containers, is an ordinary folder, whatever its last part.
    static func isPackage(_ name: String) -> Bool {
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex,
              packageExtensions.contains(name[name.index(after: dot)...].lowercased()) else { return false }
        let parts = name.split(separator: ".", omittingEmptySubsequences: false)
        let isIdentifier = parts.count >= 3 && !name.contains(" ") && (2...4).contains(parts[0].count)
            && parts[0].allSatisfy { $0.isLetter && $0.isLowercase }
        return !isIdentifier
    }
}

/// What the workers share while they walk: the tree so far, the folders still to read, and the hard links seen. One
/// lock guards all of it, and it's held only to add a folder's worth of items at once.
final class WalkState: @unchecked Sendable {
    struct Job: Sendable {
        var path: String
        /// The node that gets what's read: as its children, or added into it inside a package.
        var target: Int32
        /// Whether what's read becomes nodes of its own; inside a package it's only added up.
        var keeps: Bool
        /// Everything here is protected, so the never-touch list needn't be asked.
        var protectsAll: Bool
    }

    struct FileKey: Hashable, Sendable {
        let device: Int32
        let inode: UInt64
    }

    struct Child: Sendable {
        var name: String
        var kind: SizeTree.Kind
        var size: Int64 = 0
        var cloud: Int64 = 0
        var items: Int32 = 0
        var flags: SizeTree.Flags = []
        /// Set for a file with more than one hard link, which counts only where it's seen first.
        var link: FileKey?
    }

    struct Visit: Sendable {
        /// Which of the batch's children it is, or nil inside a package.
        var child: Int?
        var path: String
        var keeps: Bool
        var protectsAll: Bool
    }

    /// One folder's worth, ready to add.
    struct Batch: Sendable {
        var children: [Child] = []
        var visits: [Visit] = []
        /// Inside a package: what's added to it.
        var bytes: Int64 = 0
        var cloud: Int64 = 0
        var items: Int32 = 0
        var links: [(FileKey, Int64)] = []
        var isUnreadable = false
        var isInCloud = false
        var isElsewhere = false
        var isStopped = false
    }

    private let condition = NSCondition()
    private var jobs: [Job] = []
    private var busy = 0
    private var stopped = false
    private var seenLinks: Set<FileKey> = []
    private let interval: UInt64
    private var lastReport: UInt64 = 0
    private var isReporting = false
    private var bytes: Int64 = 0
    private var items = 0
    private(set) var folders = 0

    let rootPath: String
    let neverTouch: NeverTouch?
    var nodes: [SizeTree.Node]
    var names: [UInt8]
    var unreadable: [String] = []

    init(rootPath: String, rootName: String, neverTouch: NeverTouch?, interval: TimeInterval) {
        self.rootPath = rootPath
        self.neverTouch = neverTouch
        self.interval = UInt64(max(0, interval) * 1e9)
        names = Array(rootName.utf8)
        nodes = [SizeTree.Node(nameStart: 0, parent: -1, nameLength: UInt16(clamping: names.count), kind: .folder)]
        lastReport = DispatchTime.now().uptimeNanoseconds
    }

    var isStopped: Bool {
        condition.lock()
        defer { condition.unlock() }
        return stopped
    }

    func stop() {
        condition.lock()
        stopped = true
        condition.broadcast()
        condition.unlock()
    }

    func add(_ job: Job) {
        condition.lock()
        jobs.append(job)
        condition.unlock()
    }

    /// The next folder to read, waiting while others are being read and may turn up more. Nil once every folder is
    /// read, or the walk is stopped.
    func next() -> Job? {
        condition.lock()
        defer { condition.unlock() }
        while true {
            if stopped { return nil }
            if let job = jobs.popLast() {
                busy += 1
                return job
            }
            if busy == 0 { return nil }
            condition.wait()
        }
    }

    /// Adds what one folder holds. Returns how the walk is going when it's time to say so.
    func commit(_ job: Job, _ batch: Batch) -> SpaceWalkProgress? {
        condition.lock()
        defer { condition.unlock() }
        busy -= 1
        defer { condition.broadcast() }
        if batch.isStopped {
            stopped = true
            return nil
        }
        let target = Int(job.target)
        if batch.isUnreadable {
            nodes[target].flags.insert(.unreadable)
            unreadable.append(job.path)
        }
        if batch.isInCloud { nodes[target].flags.insert(.inCloud) }
        if batch.isElsewhere { nodes[target].flags.insert(.elsewhere) }
        folders += 1

        let first = nodes.count
        if job.keeps {
            nodes[target].firstChild = Int32(first)
            nodes[target].childCount = Int32(batch.children.count)
            nodes.reserveCapacity(first + batch.children.count)
            for child in batch.children {
                var size = child.size
                if let key = child.link, !seenLinks.insert(key).inserted { size = 0 }
                let nameStart = names.count
                names.append(contentsOf: child.name.utf8)
                nodes.append(SizeTree.Node(size: size, cloud: child.cloud, nameStart: nameStart, parent: job.target,
                                           items: child.items, nameLength: UInt16(clamping: names.count - nameStart),
                                           kind: child.kind, flags: child.flags))
                bytes += size
                items += Int(child.items)
            }
        } else {
            var size = batch.bytes
            for (key, linked) in batch.links where seenLinks.insert(key).inserted { size += linked }
            nodes[target].size += size
            nodes[target].cloud += batch.cloud
            nodes[target].items += batch.items
            bytes += size
            items += Int(batch.items)
        }
        for visit in batch.visits {
            let node = visit.child.map { Int32(first + $0) } ?? job.target
            jobs.append(Job(path: visit.path, target: node, keeps: visit.keeps, protectsAll: visit.protectsAll))
        }

        let now = DispatchTime.now().uptimeNanoseconds
        guard !isReporting, now - lastReport >= interval else { return nil }
        isReporting = true
        lastReport = now
        return SpaceWalkProgress(current: job.path, bytes: bytes, items: items, folders: folders,
                                 unreadable: unreadable.count)
    }

    /// Lets the next report through, so reports never overlap.
    func reported() {
        condition.lock()
        isReporting = false
        condition.unlock()
    }

    /// The finished tree: each folder's size is what's in it, added up from the bottom. Every child comes after its
    /// folder in `nodes`, so one pass from the end is enough.
    func tree(stopped: Bool) -> SizeTree {
        condition.lock()
        defer { condition.unlock() }
        for index in stride(from: nodes.count - 1, to: 0, by: -1) {
            let parent = Int(nodes[index].parent)
            nodes[parent].size += nodes[index].size
            nodes[parent].cloud += nodes[index].cloud
            nodes[parent].items += nodes[index].items
        }
        return SizeTree(rootPath: rootPath, nodes: nodes, names: names, unreadable: unreadable.sorted(),
                        isPartial: stopped, neverTouch: neverTouch)
    }
}
