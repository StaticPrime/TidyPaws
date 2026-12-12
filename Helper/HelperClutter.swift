import Foundation
import TidyPawsKit

/// What Clutter's last scans keep for later: Large & Old Files' finds, to group another way, the SHA-256s Duplicates
/// worked out, so an unchanged file is never read through twice, and Similar Images' finds, which know the RAW file or
/// Live Photo movie that goes with each picture.
struct ClutterState {
    var largeFiles: LargeFilesScan?
    var grouping = LargeFilesScan.Grouping.kind
    var hashes: HashCache?
    var similar: SimilarImagesScan?
}

/// Clutter: Large & Old Files, Duplicates, Similar Images and Downloads, in the folder the person chose. They only look; what's chosen
/// goes to the Trash, or for duplicates the person keeps both of, shares its space with the copy that stays.
extension HelperCore {
    /// Where Clutter looks: the folder or drive chosen in the window, or the home folder, as it is if the folder chosen
    /// is somewhere Clutter leaves out, such as inside Library.
    var clutterFolder: String {
        guard let chosen = settings.clutterFolder.map(NeverTouch.canonical),
              !Clutter.isLeftOut(chosen, home: environment.home) else { return environment.home }
        return chosen
    }

    private var hashesFile: URL { supportFolder.appendingPathComponent("Hashes.plist") }
    private var printsFile: URL { supportFolder.appendingPathComponent("Pictures.plist") }

    /// Scans with one of Clutter's tools, as part of a scan of several. `before` is what the tools before it found.
    func clutterScan(_ tool: Tool, state: WorkState, before: Int64) async -> ToolResults {
        let root = clutterFolder
        let neverTouch = neverTouch
        let ignored: @Sendable (String) -> Bool = { [settings] in settings.isIgnored($0) }
        switch tool {
        case .largeFiles:
            let scanner = LargeFilesScanner(neverTouch: neverTouch, minimumSize: settings.largeFileMinimum,
                                            isIgnored: ignored)
            let scan = await Task.detached(priority: .userInitiated) {
                scanner.scan(root, progress: { state.report($0, before + $1) }, shouldStop: { state.isStopping })
            }.value
            clutter.largeFiles = scan
            return ToolResults(tool: tool, scannedAt: scan.scannedAt, groups: scan.resultGroups(by: clutter.grouping),
                               unreadable: scan.unreadable, isPartial: scan.isPartial)
        case .duplicates:
            let cache = hashCache()
            let finder = DuplicateFinder(neverTouch: neverTouch, minimumSize: settings.duplicateMinimum, cache: cache,
                                         isIgnored: ignored)
            let smart = SmartSelect(home: environment.home)
            let scan = await Task.detached(priority: .userInitiated) {
                finder.scan([root], progress: { state.report($0, before + $1) }, shouldStop: { state.isStopping })
            }.value
            save(cache)
            return ToolResults(tool: tool, scannedAt: scan.scannedAt, groups: scan.resultGroups(keeping: smart),
                               unreadable: scan.unreadable, isPartial: scan.isPartial)
        case .similarImages:
            // The Imaging service reads the pictures; the prints it worked out before are remembered, and let go of
            // once the scan is through, since each takes a few KB.
            let cache = printCache()
            let scan = await ImagingClient().scan(roots: [root], level: settings.similarityLevel, neverTouch: neverTouch,
                                                  isIgnored: ignored, cache: cache,
                                                  progress: { state.report($0, before + $1) },
                                                  shouldStop: { state.isStopping })
            save(cache)
            clutter.similar = scan
            return ToolResults(tool: tool, scannedAt: scan.scannedAt, groups: scan.resultGroups(),
                               unreadable: scan.unreadable, isPartial: scan.isPartial)
        case .downloads:
            // Downloads is about the Downloads folder, wherever else Clutter looks.
            await readAppsIfNeeded()
            let names = apps?.apps.map(\.name) ?? appRecords.values.map(\.bundle.name)
            let scanner = DownloadsScanner(neverTouch: neverTouch, installedApps: names, isIgnored: ignored)
            let scan = await Task.detached(priority: .userInitiated) {
                scanner.scan(progress: { state.report($0, before + $1) }, shouldStop: { state.isStopping })
            }.value
            return ToolResults(tool: tool, scannedAt: scan.scannedAt, groups: scan.resultGroups(),
                               unreadable: scan.unreadable, isPartial: scan.isPartial)
        default:
            return ToolResults(tool: tool)
        }
    }

    /// Large & Old Files' last scan, grouped another way, without what's on the Ignore List since.
    func groupLargeFiles(_ grouping: LargeFilesScan.Grouping) -> HelperReply {
        clutter.grouping = grouping
        guard let scan = clutter.largeFiles, var found = results[.largeFiles], scan.scannedAt == found.scannedAt else {
            return HelperReply(snapshot: snapshot)
        }
        found.groups = scan.resultGroups(by: grouping).compactMap { group in
            var group = group
            group.items.removeAll { settings.isIgnored($0.path) }
            return group.items.isEmpty ? nil : group
        }
        results[.largeFiles] = found
        return HelperReply(snapshot: snapshot, results: found)
    }

    /// Similar Images' last scan grouped again at another step, without what's on the Ignore List since, and the step
    /// kept for the next scan.
    func matchSimilarImages(_ level: SimilarityLevel) -> HelperReply {
        guard work == nil else { return HelperReply(error: Self.busyReason) }
        var new = settings
        new.similarityLevel = level
        let saved = change(new)
        guard saved.error == nil else { return saved }
        guard let scan = clutter.similar, var found = results[.similarImages], scan.scannedAt == found.scannedAt else {
            return HelperReply(snapshot: snapshot)
        }
        let finder = SimilarImageFinder(neverTouch: neverTouch, level: level, cache: printCache())
        let regrouped = finder.regroup(scan)
        clutter.similar = regrouped
        found.groups = regrouped.resultGroups().compactMap { group in
            var group = group
            group.items.removeAll { settings.isIgnored($0.path) }
            return group.items.count > 1 ? group : nil
        }
        found.isPartial = regrouped.isPartial
        results[.similarImages] = found
        return HelperReply(snapshot: snapshot, results: found)
    }

    func clutterRemoval() -> ClutterRemoval {
        ClutterRemoval(remover: Remover(neverTouch: neverTouch), keepBoth: KeepBoth(neverTouch: neverTouch))
    }

    // MARK: Remembered SHA-256s

    private func hashCache() -> HashCache {
        if let cache = clutter.hashes { return cache }
        let snapshot = (try? Data(contentsOf: hashesFile))
            .flatMap { try? PropertyListDecoder().decode(HashCache.Snapshot.self, from: $0) }
        let cache = HashCache(snapshot: snapshot ?? HashCache.Snapshot())
        clutter.hashes = cache
        return cache
    }

    // MARK: Remembered pictures

    /// The prints Similar Images worked out before, read for a scan and let go of after it.
    private func printCache() -> ImagePrintCache {
        let snapshot = (try? Data(contentsOf: printsFile))
            .flatMap { try? PropertyListDecoder().decode(ImagePrintCache.Snapshot.self, from: $0) }
        return ImagePrintCache(snapshot: snapshot ?? ImagePrintCache.Snapshot())
    }

    private func save(_ cache: ImagePrintCache) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(cache.snapshot()) else { return }
        try? data.write(to: printsFile, options: .atomic)
        chmod(printsFile.path, 0o600)
    }

    private func save(_ cache: HashCache) {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(cache.snapshot()) else { return }
        try? data.write(to: hashesFile, options: .atomic)
        chmod(hashesFile.path, 0o600)
    }
}
