import Foundation
import TidyPawsKit

/// Space Map and Cloud Folders: what takes the space on a disk, and how much of each cloud folder is kept on this Mac.
/// Both only look until the person chooses something: Space Map's choices go to the Trash, and a cloud file's download
/// is removed, so it's only in the cloud, or the file itself goes to the Trash, which deletes it from the cloud too.
extension HelperCore {
    static let noMapReason = "That Space Map is no longer there. Look at the disk again."
    static let notInMapReason = "It wasn’t in the last look at the disk."
    static let notInCloudReason = "It wasn’t in the last look at the cloud folders."

    // MARK: Space Map

    /// Walks a volume or folder and keeps what it found, for the window to read a level at a time.
    func mapSpace(_ path: String) async -> HelperReply {
        guard work == nil else { return HelperReply(error: Self.busyReason) }
        let root = NeverTouch.canonical(path)
        spaceTree = nil
        spaceMap = nil
        let state = begin([.spaceMap], .scanning)
        let watching = watch(state)
        let walker = SpaceWalker(neverTouch: neverTouch)
        let tree = await Task.detached(priority: .userInitiated) {
            walker.sizeTree(of: root, progress: { state.report($0.current, $0.bytes) }, shouldStop: { state.isStopping })
        }.value
        watching.cancel()
        let url = URL(fileURLWithPath: root)
        let values = try? url.resourceValues(forKeys: [.isVolumeKey, .volumeLocalizedNameKey])
        let isVolume = root == "/" || values?.isVolume == true
        let name = isVolume ? (values?.volumeLocalizedName ?? FileManager.default.displayName(atPath: root))
            : FileManager.default.displayName(atPath: root)
        spaceTree = tree
        spaceMap = tree.summary(name: name, walkedAt: Date(), volume: isVolume ? try? VolumeSpace.of(root) : nil)
        end()
        return HelperReply(snapshot: snapshot, spaceLevel: tree.level(tree.rootPath))
    }

    func spaceLevel(_ path: String) -> HelperReply {
        guard let spaceTree else { return HelperReply(error: Self.noMapReason, snapshot: snapshot) }
        return HelperReply(snapshot: snapshot, spaceLevel: spaceTree.level(path))
    }

    func closeSpaceMap() -> HelperReply {
        guard work?.tools.contains(.spaceMap) != true else { return HelperReply(error: Self.busyReason) }
        spaceTree = nil
        spaceMap = nil
        if cleaned?.tools.contains(.spaceMap) == true { cleaned = nil }
        changed()
        return HelperReply(snapshot: snapshot)
    }

    /// Moves what was chosen in the last walk to the Trash, each once it's checked again, and takes it out of the map.
    func trashFromSpaceMap(_ paths: [String]) async -> HelperReply {
        guard work == nil else { return HelperReply(error: Self.busyReason) }
        if let problem = cleaningProblem { return HelperReply(error: problem) }
        guard let tree = spaceTree else { return HelperReply(error: Self.noMapReason) }
        var requests: [Remover.Request] = []
        var report = CleanReport(tools: [.spaceMap])
        for path in Array(Set(paths)).sorted() {
            guard let entry = tree.entry(at: path), entry.path != nil else {
                report.skipped.append(Skip(path: path, reason: Self.notInMapReason))
                continue
            }
            guard entry.canBeSelected, path != tree.rootPath else {
                report.skipped.append(Skip(path: path, reason: neverTouch.reason(for: path) ?? NeverTouch.pathReason))
                continue
            }
            requests.append(Remover.Request(path: path, scope: .item, removal: .trash))
        }
        let outcome = await trash(requests, tool: .spaceMap, into: &report)
        for item in outcome.trashed { spaceTree?.remove(item.original) }
        if let tree = spaceTree, var summary = spaceMap {
            summary.revision += 1
            summary.bytes = tree.bytes
            summary.cloudBytes = tree.cloudBytes
            summary.items = tree.items
            if summary.volume != nil { summary.volume = try? VolumeSpace.of(tree.rootPath) }
            spaceMap = summary
        }
        changed()
        return HelperReply(snapshot: snapshot, cleaned: report)
    }

    // MARK: Cloud Folders

    private func cloudFolders() -> CloudFolders {
        CloudFolders(home: environment.home, walker: SpaceWalker(neverTouch: nil))
    }

    /// Measures every cloud folder on this Mac.
    func measureCloud() async -> HelperReply {
        guard work == nil else { return HelperReply(error: Self.busyReason) }
        let state = begin([.cloudFolders], .scanning)
        let watching = watch(state)
        let folders = cloudFolders()
        let reports = await Task.detached(priority: .userInitiated) {
            folders.measureAll(progress: { state.report($0.current, $0.bytes) }, shouldStop: { state.isStopping })
        }.value
        watching.cancel()
        cloud = reports
        cloudMeasuredAt = Date()
        end()
        return HelperReply(snapshot: snapshot, cloud: reports)
    }

    /// Removes the downloads of these files, which stay in the cloud.
    func removeCloudDownloads(_ paths: [String]) async -> HelperReply {
        guard work == nil else { return HelperReply(error: Self.busyReason) }
        if let problem = cleaningProblem { return HelperReply(error: problem) }
        let files = cloudFiles(paths)
        var report = CleanReport(tools: [.cloudFolders], skipped: files.missing)
        guard !files.found.isEmpty else { return HelperReply(snapshot: snapshot, cleaned: report) }
        let state = begin([.cloudFolders], .cleaning)
        let watching = watch(state)
        let folders = cloudFolders()
        let ledger = ledger
        let chosen = files.found
        let outcome = await Task.detached(priority: .userInitiated) {
            Result {
                let entry = try ledger.begin(tool: .cloudFolders, planned: chosen.map(\.path))
                var freed: [String: Int64] = [:]
                var done = CleanReport(tools: [.cloudFolders])
                for file in chosen {
                    if state.isStopping { break }
                    state.report(file.path, done.freed)
                    do {
                        let bytes = try folders.evict(file.path)
                        freed[file.path] = bytes
                        done.freed += bytes
                    } catch {
                        done.skipped.append(Skip(path: file.path, reason: error.localizedDescription))
                    }
                }
                try ledger.finish(entry, report: done, trashed: [])
                return (done, freed)
            }
        }.value
        watching.cancel()
        revision += 1
        switch outcome {
        case let .success((done, freed)):
            report.add(done)
            updateCloud(removing: freed, trashed: false)
        case let .failure(error):
            end()
            return HelperReply(error: error.localizedDescription, snapshot: snapshot)
        }
        cleaned = report
        end()
        return HelperReply(snapshot: snapshot, cleaned: report, cloud: cloud)
    }

    /// Moves these files in cloud folders to the Trash, which deletes them from the cloud as well.
    func trashCloudFiles(_ paths: [String]) async -> HelperReply {
        guard work == nil else { return HelperReply(error: Self.busyReason) }
        if let problem = cleaningProblem { return HelperReply(error: problem) }
        let files = cloudFiles(paths)
        var report = CleanReport(tools: [.cloudFolders], skipped: files.missing)
        let requests = files.found.map {
            Remover.Request(path: $0.path, scope: .item, removal: .trash, modified: $0.modified)
        }
        let outcome = await trash(requests, tool: .cloudFolders, into: &report)
        updateCloud(removing: Dictionary(outcome.trashed.map { ($0.original, $0.bytes) }, uniquingKeysWith: +),
                    trashed: true)
        return HelperReply(snapshot: snapshot, cleaned: report, cloud: cloud)
    }

    /// The files asked for that the last measure found, and a skip for each it didn't.
    private func cloudFiles(_ paths: [String]) -> (found: [CloudFile], missing: [Skip]) {
        let known = Dictionary((cloud ?? []).flatMap(\.largeFiles).map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        var found: [CloudFile] = []
        var missing: [Skip] = []
        for path in Array(Set(paths)).sorted() {
            if let file = known[path] { found.append(file) } else { missing.append(Skip(path: path, reason: Self.notInCloudReason)) }
        }
        return (found, missing)
    }

    /// Takes what went out of the last measure: a removed download is in the cloud now, a file in the Trash is gone.
    private func updateCloud(removing gone: [String: Int64], trashed: Bool) {
        guard var reports = cloud, !gone.isEmpty else { return }
        for index in reports.indices {
            let files = reports[index].largeFiles.filter { gone[$0.path] != nil }
            guard !files.isEmpty else { continue }
            for file in files {
                reports[index].onThisMac = max(0, reports[index].onThisMac - (gone[file.path] ?? 0))
                if !trashed { reports[index].inCloud += file.bytes }
            }
            reports[index].largeFiles.removeAll { gone[$0.path] != nil }
        }
        cloud = reports
        cloudMeasuredAt = Date()
    }

    // MARK: Moving to the Trash

    /// Moves each to the Trash as one piece of work with its own entry in Activity, and adds how it went to `report`.
    private func trash(_ requests: [Remover.Request], tool: Tool, into report: inout CleanReport) async -> Remover.Outcome {
        guard !requests.isEmpty else { return Remover.Outcome() }
        let state = begin([tool], .cleaning)
        let watching = watch(state)
        let remover = Remover(neverTouch: neverTouch)
        let ledger = ledger
        let result = await Task.detached(priority: .userInitiated) {
            Result {
                let entry = try ledger.begin(tool: tool, planned: requests.map(\.path))
                var outcome = Remover.Outcome()
                for request in requests {
                    if state.isStopping { break }
                    state.report(request.path, outcome.trashedBytes)
                    outcome.add(remover.remove(request))
                }
                var done = CleanReport(tools: [tool], freed: outcome.freed, trashedBytes: outcome.trashedBytes,
                                       removedFiles: outcome.removedFiles, trashedItems: outcome.trashed.count,
                                       skipped: outcome.skipped)
                done.tools = [tool]
                try ledger.finish(entry, report: done, trashed: outcome.trashed)
                return outcome
            }
        }.value
        watching.cancel()
        revision += 1
        var outcome = Remover.Outcome()
        switch result {
        case let .success(done): outcome = done
        case let .failure(error): report.skipped += requests.map { Skip(path: $0.path, reason: error.localizedDescription) }
        }
        report.freed += outcome.freed
        report.trashedBytes += outcome.trashedBytes
        report.removedFiles += outcome.removedFiles
        report.trashedItems += outcome.trashed.count
        report.skipped += outcome.skipped
        cleaned = report
        end()
        return outcome
    }
}
