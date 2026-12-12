import AppKit
import TidyPawsKit

/// What's to be done with the files chosen in Cloud Folders.
enum CloudAction: String, Identifiable {
    /// Remove their downloads: they stay in the cloud, and come back when they're opened.
    case removeDownloads
    /// Move them to the Trash, which deletes them from the cloud, on every device.
    case moveToTrash
    var id: Self { self }
}

/// A disk or folder Space Map can look at.
struct SpaceTarget: Identifiable, Hashable {
    var path: String
    var name: String
    /// Its whole size and what's free, for a volume.
    var total: Int64?
    var available: Int64?
    var isVolume: Bool
    var id: String { path }

    /// The Mac's own disk, the home folder, and every other disk that's mounted where people can see it.
    static func all() -> [SpaceTarget] {
        let keys: [URLResourceKey] = [.volumeLocalizedNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey,
                                      .volumeIsBrowsableKey, .volumeIsRootFileSystemKey]
        var targets: [SpaceTarget] = []
        for url in FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: [.skipHiddenVolumes]) ?? [] {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.volumeIsBrowsable != false else { continue }
            let target = SpaceTarget(path: url.path, name: values.volumeLocalizedName ?? url.lastPathComponent,
                                     total: values.volumeTotalCapacity.map(Int64.init),
                                     available: values.volumeAvailableCapacity.map(Int64.init), isVolume: true)
            if values.volumeIsRootFileSystem == true { targets.insert(target, at: 0) } else { targets.append(target) }
        }
        let home = NSHomeDirectory()
        targets.insert(SpaceTarget(path: home, name: "Home Folder", isVolume: false),
                       at: min(1, targets.count))
        return targets
    }
}

/// Space Map and Cloud Folders: what's on a disk, and how much of each cloud folder is on this Mac.
extension AppModel {
    // MARK: Space Map

    /// Walks a disk or folder, and opens its top level.
    func mapSpace(_ path: String) {
        go(.spaceMap)
        spaceLevel = nil
        spaceChosen = [:]
        Task {
            if let level = await send(.mapSpace(path))?.spaceLevel { spaceLevel = level }
        }
    }

    /// Has Space Map look at a folder the person picks.
    func chooseSpaceFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Look Here"
        panel.message = "Choose a folder or drive for Space Map to look at."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        mapSpace(url.path)
    }

    /// Opens a folder of the last walk.
    func openSpace(_ path: String) {
        Task {
            if let level = await send(.spaceLevel(path))?.spaceLevel { spaceLevel = level }
        }
    }

    func isChosen(_ entry: SpaceMapEntry) -> Bool { entry.path.map { spaceChosen[$0] != nil } ?? false }

    /// Ticks or unticks something in Space Map. What's inside something ticked is already going with it, so ticking a
    /// folder unticks what's in it, and what's in a ticked folder can't be ticked on its own.
    func toggle(_ entry: SpaceMapEntry) {
        guard entry.canBeSelected, let path = entry.path else { return }
        if spaceChosen[path] != nil {
            spaceChosen[path] = nil
            return
        }
        guard containingChoice(of: path) == nil else { return }
        spaceChosen = spaceChosen.filter { !$0.key.hasPrefix(path + "/") }
        spaceChosen[path] = entry
    }

    /// The ticked folder `path` is in, if it's in one.
    func containingChoice(of path: String) -> String? {
        spaceChosen.keys.first { path.hasPrefix($0 + "/") }
    }

    var spaceChosenBytes: Int64 { spaceChosen.values.reduce(0) { $0 + $1.bytes } }

    func trashSpaceChosen() {
        confirmingSpaceTrash = false
        let paths = Array(spaceChosen.keys)
        guard !paths.isEmpty else { return }
        Task {
            guard let reply = await send(.trashFromSpaceMap(paths)) else { return }
            let skipped = Set((reply.cleaned?.skipped ?? []).map(\.path))
            spaceChosen = spaceChosen.filter { skipped.contains($0.key) }
            if let path = spaceLevel?.entry.path { openSpace(path) }
        }
    }

    /// Reads the shown level again when the walk changes, and forgets it when the walk is closed.
    func takeSpace(_ snapshot: HelperSnapshot) {
        if let measured = snapshot.cloudMeasuredAt, measured != seenCloud {
            seenCloud = measured
            loadCloud()
        }
        guard let map = snapshot.spaceMap else {
            if snapshot.work?.tools.contains(.spaceMap) != true {
                spaceLevel = nil
                spaceChosen = [:]
            }
            seenSpaceRevision = nil
            return
        }
        let seen = (map.walkedAt, map.revision)
        guard seenSpaceRevision.map({ $0 != seen }) ?? true else { return }
        let fresh = seenSpaceRevision?.0 != map.walkedAt
        seenSpaceRevision = seen
        if fresh || spaceLevel == nil {
            openSpace(map.root)
        } else if let path = spaceLevel?.entry.path {
            openSpace(path)
        }
    }

    // MARK: Cloud Folders

    func measureCloud() {
        go(.cloudFolders)
        cloudChosen = []
        Task {
            if let reports = await send(.measureCloud)?.cloud { take(cloud: reports) }
        }
    }

    func loadCloud() {
        guard !loadingCloud else { return }
        loadingCloud = true
        Task {
            if let reports = await send(.cloudFolders)?.cloud { take(cloud: reports) }
            loadingCloud = false
        }
    }

    private func take(cloud reports: [CloudFolderReport]) {
        cloud = reports
        let files = Set(reports.flatMap(\.largeFiles).filter { !$0.isPinned }.map(\.path))
        cloudChosen = cloudChosen.intersection(files)
        if cloudFolder == nil || !reports.contains(where: { $0.id == cloudFolder }) { cloudFolder = reports.first?.id }
    }

    /// The cloud folder open.
    var openCloudFolder: CloudFolderReport? { cloud?.first { $0.id == cloudFolder } ?? cloud?.first }

    func toggle(_ file: CloudFile) {
        guard !file.isPinned else { return }
        if cloudChosen.contains(file.path) { cloudChosen.remove(file.path) } else { cloudChosen.insert(file.path) }
    }

    /// The files chosen in the folder that's open.
    var cloudChosenFiles: [CloudFile] { openCloudFolder?.largeFiles.filter { cloudChosen.contains($0.path) } ?? [] }

    func perform(_ action: CloudAction) {
        confirmingCloud = nil
        let paths = cloudChosenFiles.map(\.path)
        guard !paths.isEmpty else { return }
        Task {
            let command: HelperCommand = action == .removeDownloads ? .removeCloudDownloads(paths) : .trashCloudFiles(paths)
            if let reports = await send(command)?.cloud { take(cloud: reports) }
        }
    }

    /// Closes Space Map's walk or the cloud folders' report of what was done.
    func dismissMeasure(_ page: Page) {
        if page == .spaceMap {
            spaceLevel = nil
            spaceChosen = [:]
            perform(.closeSpaceMap)
        } else if snapshot?.cleaned?.tools.contains(.cloudFolders) == true {
            perform(.dismiss([.cloudFolders]))
        }
    }

    #if DEBUG
    /// For `-TPSnapshots`: shows a made-up Space Map level and cloud folders.
    func show(spaceLevel level: SpaceMapLevel?, chosen: [SpaceMapEntry] = [], cloud reports: [CloudFolderReport]? = nil,
              cloudChosen files: Set<String> = []) {
        spaceLevel = level
        spaceChosen = Dictionary(chosen.compactMap { entry in entry.path.map { ($0, entry) } }, uniquingKeysWith: { a, _ in a })
        cloud = reports
        cloudFolder = reports?.first?.id
        cloudChosen = files
    }
    #endif
}
