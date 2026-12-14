#if DEBUG
import AppKit
import TidyPawsKit

/// `TidyPaws Helper -TPSelfTest YES`: runs every tool on this Mac as a dry run, prints what it would offer, and checks
/// that looking changed nothing. Then it quits. Nothing is removed.
@MainActor
enum HelperSelfTest {
    static func run() -> Bool {
        guard UserDefaults.standard.bool(forKey: "TPSelfTest") else { return false }
        let environment = PathEnvironment.current()
        let neverTouch = NeverTouch(home: environment.home, appBundles: [HelperDelegate.app.path],
                                    extraFolders: environment.folders)
        var failed = false
        do {
            let book = try RuleBook.bundled(environment: environment, neverTouch: neverTouch)
            print("Rules: \(book.rules.count), all pass the rules for rules.")
            print("Full Disk Access: \(Access.hasFullDiskAccess(home: environment.home) ? "given" : "not given")")
            for tool in Tool.tidyUp {
                // Only where the person may write: macOS keeps writing its own logs, and TidyPaws couldn't.
                let places = book.places(for: tool, in: environment).filter { access($0, W_OK) == 0 }
                let before = places.map(listing)
                // TidyPaws looking by itself first: that must change nothing.
                let containers = Access.hasFullDiskAccess(home: environment.home)
                let looked = RuleScanner(book: book, environment: environment, neverTouch: neverTouch,
                                         readsAppContainers: containers, readsPersonalFolders: containers).scan(tool)
                for (place, listed) in zip(places, before) {
                    let now = listing(place)
                    guard now != listed else { continue }
                    let names = { (lines: [String]) in Set(lines.map { String($0.prefix { $0 != "\t" }) }) }
                    let changed = names(Array(Set(now).symmetricDifference(listed)))
                    // Apps and macOS keep writing their own files, such as their preferences, as the scan goes, which
                    // changes their dates and their folders'; reading never does. What appeared or went, where a rule
                    // looks, is what a dry run could have done.
                    let appearedOrWent = names(now).symmetricDifference(names(listed))
                    let looked = appearedOrWent.filter { looksAt(place + "/" + $0, rules: book.rules(for: tool), in: environment) }
                    if looked.isEmpty {
                        print("  (Something else changed \(changed.sorted().joined(separator: ", ")) in \(place) meanwhile.)")
                    } else {
                        print("  FAILED: looking changed what’s in \(place): \(looked.sorted().joined(separator: ", "))")
                        failed = true
                    }
                }
                // Then asking developer tools what their own clean-ups would remove, which lets them keep their own
                // records as they answer, such as CoreSimulator's log.
                let start = Date()
                let asks = book.rules(for: tool).contains { $0.command != nil }
                let results = asks ? RuleScanner(book: book, environment: environment, neverTouch: neverTouch,
                                                 tools: .onThisMac(environment: environment),
                                                 readsAppContainers: containers,
                                                 readsPersonalFolders: containers).scan(tool) : looked
                let seconds = Date().timeIntervalSince(start)
                print("\n\(tool.title): \(Sizes.text(results.bytes)) in \(results.itemCount) items, "
                    + "\(Sizes.text(results.selectedBytes)) ticked, in \(String(format: "%.1f", seconds)) s")
                for group in results.groups {
                    print("  \(group.title): \(Sizes.text(group.bytes)) in \(group.items.count) items")
                    for item in group.items.prefix(5) {
                        print("    \(Sizes.text(item.bytes))  \(item.name)\(item.blockedBy.map { " (quit \($0) first)" } ?? "")")
                    }
                }
                if !results.unreadable.isEmpty { print("  Couldn’t look in: \(results.unreadable.joined(separator: ", "))") }
                // What a tool removes itself, with its own command, may be kept anywhere that tool chooses.
                let removedByTidyPaws = results.groups.filter { $0.removal != .command }
                for item in removedByTidyPaws.flatMap(\.items) where neverTouch.reason(for: item.path) != nil {
                    print("  FAILED: offered something never to be touched: \(item.path)")
                    failed = true
                }
            }
            if !uninstaller(environment: environment, neverTouch: neverTouch, book: book) { failed = true }
            if !appWatcher() { failed = true }
            updater(environment: environment)
            if !clutter(environment: environment, neverTouch: neverTouch) { failed = true }
            if !space(environment: environment, neverTouch: neverTouch) { failed = true }
            if !speed(environment: environment, neverTouch: neverTouch) { failed = true }
            if !privacy(environment: environment) { failed = true }
            if !monitor() { failed = true }
        } catch {
            print("FAILED: \(error.localizedDescription)")
            failed = true
        }
        print(failed ? "\nSelf-test FAILED" : "\nSelf-test passed")
        exit(failed ? 1 : 0)
    }

    /// Looks at every app and what it keeps, as Applications does: the apps' folders must be as they were, and nothing
    /// offered may be on the never-touch list.
    private static func uninstaller(environment: PathEnvironment, neverTouch: NeverTouch, book: RuleBook) -> Bool {
        var finder = AppFileFinder(environment: environment, neverTouch: neverTouch)
        let runner = CommandRunner.system(environment: environment)
        let receipts = ReceiptIndex { PackageReceipts.listing($0, runner: runner) }
        finder.receipts = { receipts.receipts(for: $0) }
        let places = AppFinder(environment: environment).places.map(\.folder).filter { access($0, W_OK) == 0 }
        let before = places.map(listing)
        let start = Date()
        let look = AppLook.run(finder: finder, running: [], state: WorkState())
        let seconds = Date().timeIntervalSince(start)
        var passed = true
        for (place, listed) in zip(places, before) where listing(place) != listed {
            print("  FAILED: looking at the apps changed what’s in \(place)")
            passed = false
        }
        let inventory = look.inventory
        print("\nUninstaller: \(inventory.apps.count) apps taking \(Sizes.text(inventory.size)), "
            + "\(Sizes.text(inventory.bytes)) freed by removing them, in \(String(format: "%.1f", seconds)) s")
        for app in inventory.apps.sorted(by: { $0.size > $1.size }).prefix(8) {
            print("  \(Sizes.text(app.size))  \(app.name)\(app.refusal == nil ? "" : " (left alone)")")
        }
        var offered: [String] = []
        for (path, files) in look.files {
            // Receipts are only ever forgotten by macOS's pkgutil, never removed as files.
            for item in files.groups.filter({ $0.id != AppFileKind.receipts.rawValue }).flatMap(\.items)
                where item.path != path && neverTouch.reason(for: item.path) != nil {
                print("  FAILED: offered something never to be touched with \(path): \(item.path)")
                passed = false
            }
            for item in files.groups.first(where: { $0.id == AppFileKind.receipts.rawValue })?.items ?? [] {
                offered.append("\(item.name) with \((path as NSString).lastPathComponent)")
                if !PackageReceipts.isForgettable(item.name) || item.selected
                    || !FileManager.default.fileExists(atPath: path) || PackageReceipts.receipt(item.name) == nil {
                    print("  FAILED: offered a receipt TidyPaws mustn't forget, or ticked it: \(item.name)")
                    passed = false
                }
            }
        }
        print("  Installer receipts offered: \(offered.isEmpty ? "none" : offered.sorted().joined(separator: ", "))")
        return leftovers(look: look, environment: environment, neverTouch: neverTouch, book: book) && passed
    }

    /// Looks for what apps no longer here left behind, and installers for apps that are, as Leftovers does: where it
    /// looks must be as it was, nothing offered may be on the never-touch list, and nothing an installed app has.
    private static func leftovers(look: AppLook.Found, environment: PathEnvironment, neverTouch: NeverTouch,
                                  book: RuleBook) -> Bool {
        var ruleNames = Set<String>()
        for pattern in book.rules.flatMap(\.paths) {
            let name = (pattern as NSString).lastPathComponent
            if !name.contains(where: { "*?[".contains($0) }) { ruleNames.insert(name) }
        }
        let finder = LeftoverFinder(environment: environment, neverTouch: neverTouch, isRegistered: AppLook.isRegistered,
                                    looksInContainers: Access.hasFullDiskAccess(home: environment.home), ruleNames: ruleNames)
        let installed = InstalledClaims(apps: look.records.values.map(\.bundle),
                                        files: look.files.values.flatMap { $0.groups.flatMap(\.items).map(\.path) })
        let places = finder.folders.filter { access($0, W_OK) == 0 }
        let before = places.map(listing)
        let start = Date()
        var found = finder.scan(installed: installed)
        let names = look.inventory.apps.map(\.name)
        let scans = [environment.home + "/Downloads", environment.home + "/Desktop"].map {
            DownloadsScanner(folder: $0, neverTouch: neverTouch, installedApps: names).scan()
        }
        if let installers = LeftoverRemoval.installers(scans) { found.groups.append(installers) }
        let seconds = Date().timeIntervalSince(start)
        var passed = true
        for (place, listed) in zip(places, before) {
            let names = { (lines: [String]) in Set(lines.map { String($0.prefix { $0 != "\t" }) }) }
            let appearedOrWent = names(listing(place)).symmetricDifference(names(listed))
            // Apps keep writing their own files as it looks; what Leftovers offered, it must not have touched.
            let offered = Set(found.groups.flatMap(\.items).map { ($0.path as NSString).lastPathComponent })
            if !appearedOrWent.isDisjoint(with: offered) {
                print("  FAILED: looking for leftovers changed what’s in \(place)")
                passed = false
            }
        }
        print("\nLeftovers: \(Sizes.text(found.bytes)) in \(found.itemCount) items, \(Sizes.text(found.selectedBytes)) ticked, "
            + "in \(String(format: "%.1f", seconds)) s")
        for group in found.groups.prefix(8) {
            print("  \(group.title): \(Sizes.text(group.bytes)) in \(group.items.count) items")
        }
        for item in found.groups.flatMap(\.items) {
            if neverTouch.reason(for: item.path) != nil {
                print("  FAILED: offered something never to be touched: \(item.path)")
                passed = false
            }
            if installed.overlaps(item.path) {
                print("  FAILED: offered something an installed app has: \(item.path)")
                passed = false
            }
        }
        return passed
    }

    /// What the Updater would offer, from Homebrew's list as it was last kept, without going online: every app read,
    /// and each matched to a cask. Apps with a feed of their own are only counted.
    /// Clutter's tools in the home folder (Duplicates only where copies usually pile up, as it reads files through):
    /// nothing offered may be protected, and the folders looked in must be as they were.
    private static func clutter(environment: PathEnvironment, neverTouch: NeverTouch) -> Bool {
        var ok = true
        let home = environment.home
        let watched = ["Downloads", "Desktop", "Documents"].map { home + "/" + $0 }.filter { access($0, W_OK) == 0 }
        let before = watched.map(listing)
        func report(_ title: String, _ results: ToolResults, _ start: Date, extra: String = "") {
            print("\n\(title): \(Sizes.text(results.bytes)) in \(results.itemCount) items, \(Sizes.text(results.selectedBytes)) ticked, "
                + "in \(String(format: "%.1f", Date().timeIntervalSince(start))) s\(extra)")
            for group in results.groups.prefix(6) {
                print("  \(group.title): \(Sizes.text(group.bytes)) in \(group.items.count) items")
            }
            for item in results.groups.flatMap(\.items) where neverTouch.reason(for: item.path) != nil {
                print("  FAILED: offered something never to be touched: \(item.path)")
                ok = false
            }
        }
        var start = Date()
        let large = LargeFilesScanner(neverTouch: neverTouch).scan(home)
        report("Large & Old Files", ToolResults(tool: .largeFiles, groups: large.resultGroups()), start,
               extra: large.unreadable.isEmpty ? "" : ", \(large.unreadable.count) folders unreadable")
        start = Date()
        let finder = DuplicateFinder(neverTouch: neverTouch)
        let copies = finder.scan(watched)
        let groups = copies.resultGroups(keeping: SmartSelect(home: home))
        report("Duplicates", ToolResults(tool: .duplicates, groups: groups), start,
               extra: ", \(copies.filesRead) files read through")
        for group in groups where group.items.contains(where: \.selected) && group.items.allSatisfy(\.selected) {
            print("  FAILED: every copy of \(group.title) is ticked")
            ok = false
        }
        start = Date()
        let similar = similarImages(watched, neverTouch: neverTouch)
        report("Similar Images", ToolResults(tool: .similarImages, groups: similar.resultGroups()), start,
               extra: ", \(similar.picturesCompared) pictures compared, \(similar.picturesFailed) unreadable")
        for group in similar.groups where group.images.count < 2 {
            print("  FAILED: a set of one picture: \(group.images.first?.path ?? "")")
            ok = false
        }
        start = Date()
        let downloads = DownloadsScanner(neverTouch: neverTouch).scan()
        report("Downloads", ToolResults(tool: .downloads, groups: downloads.resultGroups()), start)
        for (place, listed) in zip(watched, before) where listing(place) != listed {
            let names = { (lines: [String]) in Set(lines.map { String($0.prefix { $0 != "\t" }) }) }
            let changed = names(listing(place)).symmetricDifference(names(listed))
            print(changed.isEmpty ? "  (Something else changed dates in \(place) meanwhile.)"
                : "  (Something else added or removed \(changed.sorted().joined(separator: ", ")) in \(place) meanwhile.)")
        }
        return ok
    }

    /// Similar Images through the Imaging service, as the Helper runs it, waited for here; it remembers nothing.
    private static func similarImages(_ roots: [String], neverTouch: NeverTouch) -> SimilarImagesScan {
        nonisolated final class Answer: @unchecked Sendable { var scan: SimilarImagesScan? }
        let answer = Answer()
        let done = DispatchSemaphore(value: 0)
        Task.detached {
            answer.scan = await ImagingClient().scan(roots: roots, neverTouch: neverTouch, cache: ImagePrintCache())
            done.signal()
        }
        done.wait()
        return answer.scan ?? SimilarImagesScan(roots: roots, minimumSize: 0, level: .standard, scannedAt: Date(), groups: [])
    }

    /// Space Map's walk of the home folder, and Cloud Folders' measure: both only read names and sizes.
    private static func space(environment: PathEnvironment, neverTouch: NeverTouch) -> Bool {
        var ok = true
        var start = Date()
        let tree = SpaceWalker(neverTouch: neverTouch).sizeTree(of: environment.home)
        let seconds = Date().timeIntervalSince(start)
        print("\nSpace Map of the home folder: \(Sizes.text(tree.bytes)) in \(tree.items) files (\(tree.nodeCount) items kept), "
            + "\(Sizes.text(tree.cloudBytes)) only in the cloud, \(tree.unreadable.count) folders unreadable, "
            + "in \(String(format: "%.1f", seconds)) s")
        if let level = tree.level(environment.home, cap: 8) {
            for child in level.children { print("  \(Sizes.text(child.bytes))  \(child.name)\(child.isProtected ? " (protected)" : "")") }
            if level.children.reduce(0, { $0 + $1.bytes }) != level.entry.bytes {
                print("  FAILED: the top level’s items don’t add up to the whole")
                ok = false
            }
        }
        if let volume = try? VolumeSpace.of("/") {
            print("  The startup disk: \(Sizes.text(volume.used)) used, about \(Sizes.text(volume.purgeable)) purgeable, "
                + "\(Sizes.text(volume.available)) free")
        }
        start = Date()
        let folders = CloudFolders(home: environment.home)
        let reports = folders.measureAll()
        print("\nCloud Folders: \(reports.count) in \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
        for report in reports {
            print("  \(report.provider.name): \(Sizes.text(report.onThisMac)) on this Mac, \(Sizes.text(report.inCloud)) only in the "
                + "cloud, \(report.largeFiles.count) large files kept here\(report.provider.keptSince.map { " (no longer syncing: kept \($0))" } ?? (report.provider.removesDownloads ? "" : " (Finder removes its downloads)"))")
        }
        return ok
    }

    private static func updater(environment: PathEnvironment) {
        var unreadable: [String] = []
        let apps = UpdateChecker.apps(at: AppFinder(environment: environment).bundles(unreadable: &unreadable))
        let folder = environment.home + "/Library/Caches/" + TidyIdentifiers.app + "/AppUpdates/Homebrew"
        let catalog = CaskCatalogStore(folder: folder).keptCatalog()
        let feeds = apps.filter { $0.feed != nil && !$0.isFromAppStore }.count
        let offered = apps.filter { $0.feed == nil }.compactMap { UpdateFinder.candidate(for: $0, appcast: nil, catalog: catalog) }
            .filter { $0.source != .appStore }
        print("\nUpdater: \(apps.count) apps, \(feeds) with a feed of their own, "
            + (catalog == nil ? "no copy of Homebrew’s list kept yet" : "\(offered.count) newer in Homebrew’s list as kept"))
        for candidate in offered.prefix(8) {
            print("  \(candidate.appName) \(candidate.installedVersion) → \(candidate.availableVersion ?? "?")")
        }
        // What asking Apple about the App Store's apps would send, without sending it.
        let store = apps.filter(\.isFromAppStore)
        let requests = AppStoreLookup.requests(for: store.map(\.bundleID), country: AppStoreLookup.country())
        let sends = Set(requests.flatMap { URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)?.queryItems ?? [] }.map(\.name))
        print("  App Store: \(store.count) apps, asked about in \(requests.count) request\(requests.count == 1 ? "" : "s") to "
            + "\(AppStoreLookup.address.host ?? "?"), sending only \(sends.sorted().joined(separator: " and "))")
    }

    /// What the app watcher works out when an app goes, with a pretend app in a pretend home folder: it's gone, with what
    /// it kept, and every app on the Mac is still there.
    private static func appWatcher() -> Bool {
        let root = NSTemporaryDirectory() + "TidyPawsSelfTest-" + UUID().uuidString
        defer { try? FileManager.default.removeItem(atPath: root) }
        let home = root + "/home"
        let environment = PathEnvironment(home: home, temporary: root + "/tmp", cache: root + "/cache")
        let id = "org.example.tidypaws-selftest"
        let app = home + "/Applications/Pretend Gone.app"
        let cache = home + "/Library/Caches/" + id
        do {
            for folder in [app + "/Contents/MacOS", cache] {
                try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
            }
            try PropertyListSerialization.data(fromPropertyList: ["CFBundleIdentifier": id, "CFBundleName": "Pretend Gone",
                                                                 "CFBundleExecutable": "Pretend Gone"], format: .xml, options: 0)
                .write(to: URL(fileURLWithPath: app + "/Contents/Info.plist"))
            try Data([0xCF, 0xFA, 0xED, 0xFE] + [UInt8](repeating: 0, count: 28))
                .write(to: URL(fileURLWithPath: app + "/Contents/MacOS/Pretend Gone"))
            try Data(repeating: 1, count: 40_000).write(to: URL(fileURLWithPath: cache + "/data"))
        } catch {
            print("  FAILED: couldn’t make a pretend app: \(error.localizedDescription)")
            return false
        }
        let finder = AppFileFinder(environment: environment, neverTouch: NeverTouch(home: home))
        let start = Date()
        let read = AppLook.records(finder: finder)
        try? FileManager.default.removeItem(atPath: app)
        let changes = AppLook.changes(known: read.records, finder: finder, claims: read.claims, measuring: false, running: [])
        let seconds = Date().timeIntervalSince(start)
        print("\nApp watcher: \(read.records.count) apps read, \(changes.gone.count) gone, in \(String(format: "%.1f", seconds)) s")
        // The temporary folder is found again through its real path, /private/var rather than /var.
        let gone = changes.gone.map(\.record.bundle.path)
        guard gone.count == 1, gone[0].hasSuffix(String(app.dropFirst(NSTemporaryDirectory().count))) else {
            print("  FAILED: expected only the pretend app to be gone, not \(gone)")
            return false
        }
        let items = changes.gone[0].groups.flatMap(\.items)
        let kept = String(cache.dropFirst(NSTemporaryDirectory().count))
        guard items.contains(where: { $0.path.hasSuffix(kept) && $0.selected }) else {
            print("  FAILED: what the pretend app kept wasn’t offered: \(items.map(\.path))")
            return false
        }
        return true
    }

    /// Whether one of `rules` looks at `path`, or inside it: it matches a pattern its rule doesn't exclude, or a
    /// pattern reaches further in through it.
    private static func looksAt(_ path: String, rules: [Rule], in environment: PathEnvironment) -> Bool {
        rules.contains { rule in
            let name = rule.name(of: path, in: environment)
            return rule.paths.contains { pattern in
                if PathPattern.matches(path: path, pattern: pattern, in: environment) { return !rule.excludes(name: name) }
                guard let full = environment.resolve(pattern) else { return false }
                let parts = full.split(separator: "/"), mine = path.split(separator: "/")
                return parts.count > mine.count
                    && zip(parts, mine).allSatisfy { PathPattern.matches(String($1), String($0)) }
            }
        }
    }

    /// What's directly in a folder, and when each last changed: what a dry run must leave as it was.
    private static func listing(_ folder: String) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.sorted().map { name in
            let modified = Walker.Item.at(folder + "/" + name)?.modified.timeIntervalSince1970 ?? 0
            return "\(name)\t\(modified)"
        }
    }
}
#endif
