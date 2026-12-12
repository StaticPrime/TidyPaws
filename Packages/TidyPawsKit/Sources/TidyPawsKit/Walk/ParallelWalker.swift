import Foundation

/// Goes through a folder as `Walker` does, never following a link, never leaving the volume it started on and never
/// opening a file, but with a few workers reading folders side by side, each folder's items at once with
/// `getattrlistbulk`. That's several times quicker on a home folder of a million files, where `Walker` asks about each
/// one in turn. Each folder is visited before what's in it, but folders are read in no particular order, and from
/// several threads at once, so `visit` has to be safe to call that way. A folder's `links` is always 1: for a folder
/// it would only count the folders in it.
public struct ParallelWalker: Sendable {
    /// How many folders are read at once.
    public var workers: Int
    /// How long one folder may take to read before it's left out, and named as unreadable.
    public var directoryTimeout: TimeInterval

    public init(workers: Int = 4, directoryTimeout: TimeInterval = 30) {
        self.workers = workers
        self.directoryTimeout = directoryTimeout
    }

    /// Calls `visit` with `root` and everything under it until it answers `.stop`, or `shouldStop` answers true.
    /// `unreadable` hears each folder that couldn't be read. Returns false if it was stopped.
    @discardableResult
    public func walk(_ root: String, unreadable: @escaping @Sendable (String) -> Void = { _ in },
                     shouldStop: @escaping @Sendable () -> Bool = { false },
                     _ visit: @escaping @Sendable (Walker.Item) -> Walker.Answer) -> Bool {
        let rootPath = Walker.usualPath(root)
        guard let top = Walker.Item.at(rootPath) else { return true }
        if shouldStop() { return false }
        switch visit(top) {
        case .stop: return false
        case .skipInside: return true
        case .goOn: break
        }
        // What's only in the cloud stays there: nothing inside a dataless folder is listed.
        guard top.kind == .folder, !top.isDataless else { return true }
        let jobs = Jobs(first: Job(path: rootPath, depth: 0))
        let reader = DirectoryReader()
        let timeout = directoryTimeout
        let work: @Sendable () -> Void = {
            // Whatever else this thread is asked, while it walks it never downloads what's only in the cloud.
            let policy = Int32(IOPOL_TYPE_VFS_MATERIALIZE_DATALESS_FILES)
            let before = getiopolicy_np(policy, IOPOL_SCOPE_THREAD)
            setiopolicy_np(policy, IOPOL_SCOPE_THREAD, IOPOL_MATERIALIZE_DATALESS_FILES_OFF)
            defer { if before >= 0 { setiopolicy_np(policy, IOPOL_SCOPE_THREAD, before) } }
            while let job = jobs.next() {
                var found: [Job] = []
                defer { jobs.finish(adding: found) }
                if shouldStop() {
                    jobs.stop()
                    continue
                }
                let listing = reader.read(job.path, timeout: timeout) { jobs.isStopped || shouldStop() }
                switch listing.outcome {
                case .complete: break
                case .unreadable, .timedOut: unreadable(job.path)
                case .stopped: jobs.stop()
                }
                for entry in listing.entries {
                    if jobs.isStopped { break }
                    let item = Self.item(entry, in: job)
                    let answer = visit(item)
                    if answer == .stop {
                        jobs.stop()
                        break
                    }
                    // Folders on other volumes are visited, but not gone into, as with `Walker`.
                    guard answer == .goOn, item.kind == .folder, !item.isDataless, !entry.isMountPoint,
                          entry.device == top.device else { continue }
                    found.append(Job(path: item.path, depth: item.depth))
                }
            }
        }
        DispatchQueue.concurrentPerform(iterations: max(1, workers)) { _ in work() }
        return !jobs.isStopped
    }

    static func item(_ entry: DirectoryReader.Entry, in job: Job) -> Walker.Item {
        let kind: Walker.Kind = switch entry.kind {
        case .file: .file
        case .folder: .folder
        case .link: .link
        case .other: .other
        }
        let path = job.path == "/" ? "/" + entry.name : job.path + "/" + entry.name
        return Walker.Item(path: path, kind: kind, depth: job.depth + 1, device: entry.device, inode: entry.inode,
                           links: entry.links, flags: entry.flags, allocated: entry.allocated, modified: entry.modified)
    }

    /// A folder still to be read.
    struct Job: Sendable {
        var path: String
        var depth: Int
    }

    /// The folders still to read, shared by the workers. A worker with nothing to do waits for the others to find
    /// more, until none of them is reading anything.
    final class Jobs: @unchecked Sendable {
        private let condition = NSCondition()
        private var waiting: [Job]
        private var reading = 0
        private var stopped = false

        init(first: Job) {
            waiting = [first]
        }

        var isStopped: Bool { condition.withLock { stopped } }

        func stop() {
            condition.withLock {
                stopped = true
                condition.broadcast()
            }
        }

        /// The next folder to read, or nil once there are none and none can come, or the walk was stopped.
        func next() -> Job? {
            condition.lock()
            defer { condition.unlock() }
            while true {
                if stopped { return nil }
                if let job = waiting.popLast() {
                    reading += 1
                    return job
                }
                if reading == 0 { return nil }
                condition.wait()
            }
        }

        /// A folder's been read, and these were found in it.
        func finish(adding found: [Job]) {
            condition.withLock {
                reading -= 1
                waiting += found
                condition.broadcast()
            }
        }
    }
}
