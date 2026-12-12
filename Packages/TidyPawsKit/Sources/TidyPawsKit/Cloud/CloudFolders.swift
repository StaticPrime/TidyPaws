import Foundation

/// Cloud Folders: how much of iCloud Drive and each CloudStorage folder is downloaded to this Mac, which large files
/// are kept here, and removing a file's download so it's only in the cloud. It works only with what's on the Mac: it
/// never signs in anywhere, never reads a file, and never asks for anything to be downloaded.
public struct CloudFolders: Sendable {
    /// The person's home folder, where the cloud folders are.
    public var home: String
    /// What measures each folder. It never opens a file, so nothing that's only in the cloud is downloaded.
    public var walker: SpaceWalker
    /// Whether an item is set to Keep Downloaded. Tests give their own.
    public var isPinned: @Sendable (String) -> Bool
    /// Removes an item's download. Tests give their own, so no real file is ever sent back to the cloud by one.
    public var evictor: @Sendable (URL) throws -> Void
    /// The services whose downloads TidyPaws removes itself: iCloud Drive, which answers `evictUbiquitousItem`. Others
    /// are left to Remove Download in Finder.
    public var removesDownloadsFor: Set<CloudProvider.Service>

    public init(home: String = NSHomeDirectory(), walker: SpaceWalker = SpaceWalker(neverTouch: nil),
                isPinned: @escaping @Sendable (String) -> Bool = CloudFolders.keepsDownloaded,
                evictor: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.evictUbiquitousItem(at: $0) },
                removesDownloadsFor: Set<CloudProvider.Service> = [.iCloudDrive]) {
        self.home = NeverTouch.canonical(home)
        self.walker = walker
        self.isPinned = isPinned
        self.evictor = evictor
        self.removesDownloadsFor = removesDownloadsFor
    }

    /// iCloud Drive first, if it's set up, then every CloudStorage folder by name.
    public func providers() -> [CloudProvider] {
        var found: [CloudProvider] = []
        let iCloud = home + "/Library/Mobile Documents"
        if Self.isFolder(iCloud) {
            found.append(CloudProvider(path: iCloud, service: .iCloudDrive, name: "iCloud Drive",
                                       removesDownloads: removesDownloadsFor.contains(.iCloudDrive)))
        }
        let storage = home + "/Library/CloudStorage"
        var others: [CloudProvider] = []
        for folder in (try? FileManager.default.contentsOfDirectory(atPath: storage)) ?? [] where !folder.hasPrefix(".") {
            let path = storage + "/" + folder
            guard Self.isFolder(path) else { continue }
            let kept = CloudProvider.kept(folder: folder)
            let naming = CloudProvider.naming(folder: kept.folder)
            others.append(CloudProvider(path: path, service: naming.service, name: naming.name, account: naming.account,
                                        removesDownloads: removesDownloadsFor.contains(naming.service),
                                        keptSince: kept.since))
        }
        others.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        return found + others
    }

    /// How much of `provider`'s folder is on this Mac and how much only in the cloud, with the files of at least
    /// `threshold` bytes kept here, the largest `limit` of them.
    public func measure(_ provider: CloudProvider, largeFilesFrom threshold: Int64 = 100_000_000, limit: Int = 500,
                        progress: @escaping @Sendable (SpaceWalkProgress) -> Void = { _ in },
                        shouldStop: @escaping @Sendable () -> Bool = { false }) -> CloudFolderReport {
        let tree = walker.sizeTree(of: provider.path, progress: progress, shouldStop: shouldStop)
        let large = tree.largeFiles(atLeast: threshold, limit: limit).map { index, path in
            CloudFile(path: path, name: tree.name(index), bytes: tree.nodes[index].size,
                      modified: Walker.Item.at(path)?.modified, isPinned: isPinned(path),
                      isPackage: tree.nodes[index].kind == .package)
        }
        return CloudFolderReport(provider: provider, onThisMac: tree.bytes, inCloud: tree.cloudBytes, items: tree.items,
                                 largeFiles: large, unreadable: tree.unreadable, isPartial: tree.isPartial)
    }

    /// Every cloud folder, measured in turn.
    public func measureAll(largeFilesFrom threshold: Int64 = 100_000_000, limit: Int = 500,
                           progress: @escaping @Sendable (SpaceWalkProgress) -> Void = { _ in },
                           shouldStop: @escaping @Sendable () -> Bool = { false }) -> [CloudFolderReport] {
        var reports: [CloudFolderReport] = []
        for provider in providers() {
            if shouldStop() { break }
            reports.append(measure(provider, largeFilesFrom: threshold, limit: limit, progress: progress,
                                   shouldStop: shouldStop))
        }
        return reports
    }

    /// Removes the download of the file or folder at `path`, which stays in the cloud and comes back when it's opened.
    /// Returns about how much space that frees. It's refused for what isn't in a cloud folder, a whole cloud folder,
    /// a link, what's already only in the cloud, and anything set to Keep Downloaded or holding something that is.
    @discardableResult
    public func evict(_ path: String) throws -> Int64 {
        guard NeverTouch.isPlain(path) else { throw CloudEvictionError.notInCloudFolder }
        let wanted = NeverTouch.canonical(path)
        guard let provider = providers().first(where: { provider in
            let root = NeverTouch.canonical(provider.path)
            return wanted == root || wanted.hasPrefix(root + "/")
        }) else { throw CloudEvictionError.notInCloudFolder }
        guard wanted != NeverTouch.canonical(provider.path) else { throw CloudEvictionError.wholeCloudFolder }
        guard provider.removesDownloads else { throw CloudEvictionError.notSupported(service: provider.name) }
        guard let item = Walker.Item.at(wanted) else { throw CloudEvictionError.notFound }
        guard item.kind != .link else { throw CloudEvictionError.isLink }
        guard !item.isDataless else { throw CloudEvictionError.alreadyInCloud }

        var tally = SpaceTally()
        var pinned = false
        Walker().walk(wanted) { found in
            if isPinned(found.path) {
                pinned = true
                return .stop
            }
            tally.add(found)
            return .goOn
        }
        guard !pinned else { throw CloudEvictionError.keptDownloaded }
        try evictor(URL(fileURLWithPath: wanted))
        return tally.bytes
    }

    // MARK: Keep Downloaded

    /// The extended attribute the File Provider puts on what's set to Keep Downloaded, iCloud Drive's included.
    public static let pinnedAttributes = ["com.apple.fileprovider.pinned#PX", "com.apple.fileprovider.pinned"]

    /// Whether the item at `path` is set to Keep Downloaded. macOS has no URL resource value for this (up to macOS 26
    /// there are ones for whether an item is downloaded, not whether it's meant to stay), so the File Provider's own
    /// mark is looked for. Only the attribute's name is asked about: nothing is read, and nothing downloaded.
    public static func keepsDownloaded(_ path: String) -> Bool {
        pinnedAttributes.contains { getxattr(path, $0, nil, 0, 0, XATTR_NOFOLLOW) >= 0 }
    }

    static func isFolder(_ path: String) -> Bool { Walker.Item.at(path)?.kind == .folder }
}

extension SizeTree {
    /// Files and packages on this Mac of at least `threshold` bytes, the largest `limit` of them, largest first.
    func largeFiles(atLeast threshold: Int64, limit: Int) -> [(index: Int, path: String)] {
        let found = nodes.indices.dropFirst().filter { index in
            let node = nodes[index]
            return node.kind != .folder && !node.flags.contains(.inCloud) && node.size > 0 && node.size >= threshold
        }
        return found.sorted { nodes[$0].size > nodes[$1].size }.prefix(max(0, limit)).map { ($0, path(of: $0)) }
    }
}
