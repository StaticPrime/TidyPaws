import AppKit
import CoreServices
import TidyPawsKit

/// What the Helper keeps of one app from the last look, to uninstall it from.
nonisolated struct AppRecord: Sendable {
    var bundle: AppBundle
    var signing: AppBundle.Signing
    var cask: String?
}

/// Applications: looking at every app, and uninstalling or resetting one.
extension HelperCore {
    static let staleAppReason = "That app is no longer in the list. Look at the apps again, then try again."

    func appFileFinder() -> AppFileFinder {
        var finder = AppFileFinder(environment: environment, neverTouch: neverTouch, settings: settings)
        let index = receipts()
        finder.receipts = { index.receipts(for: $0) }
        return finder
    }

    /// Which apps packages installed, made again only when macOS's receipts have changed.
    func receipts() -> ReceiptIndex {
        let changed = PackageReceipts.changed()
        if let receiptIndex, receiptIndex.changed == changed, changed != nil { return receiptIndex.index }
        let runner = CommandRunner.system(environment: environment)
        let index = ReceiptIndex { PackageReceipts.listing($0, runner: runner) }
        receiptIndex = (changed, index)
        return index
    }

    func leftoverFinder() -> LeftoverFinder {
        // What Cleanup's rules name in full is a tool's, not an app's: Swift's packages, Xcode's caches.
        var ruleNames = Set<String>()
        for rule in book?.rules ?? [] {
            for pattern in rule.paths {
                let name = (pattern as NSString).lastPathComponent
                if !name.contains(where: { "*?[".contains($0) }) { ruleNames.insert(name) }
            }
        }
        return LeftoverFinder(environment: environment, neverTouch: neverTouch, settings: settings,
                              isRegistered: AppLook.isRegistered, looksInContainers: access.fullDiskAccess,
                              ruleNames: ruleNames)
    }

    func leftoverRemoval() -> LeftoverRemoval {
        let tool = HelperDelegate.app.appendingPathComponent("Contents/Helpers/tidypaws-admin").path
        return LeftoverRemoval(finder: leftoverFinder(), remover: Remover(neverTouch: neverTouch),
                               admin: { [environment] in
                                   try AdminBatch.run($0, tool: tool, runner: .system(environment: environment))
                               })
    }

    /// What the apps of the last look lay claim to, every file the uninstaller found for them included.
    func installedClaims() -> InstalledClaims {
        InstalledClaims(apps: appRecords.values.map(\.bundle),
                        files: appFiles.values.flatMap { $0.groups.flatMap(\.items).map(\.path) })
    }

    /// Looks at every app, and measures what each keeps around the Mac; then at what apps no longer here left behind,
    /// and installers for apps that are: one piece of work the window shows.
    func scanApps() async -> HelperReply {
        guard work == nil else { return HelperReply(error: Self.busyReason) }
        results[.leftovers] = nil
        let state = begin([.uninstaller, .leftovers], .scanning)
        let watching = watch(state)
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let finder = appFileFinder()
        let look = await Task.detached(priority: .userInitiated) {
            AppLook.run(finder: finder, running: running, state: state)
        }.value
        apps = look.inventory
        appRecords = look.records
        appClaims = look.claims
        appFiles = look.files
        if !state.isStopping {
            work?.tool = .leftovers
            changed()
            let leftovers = leftoverFinder(), installed = installedClaims()
            let names = look.inventory.apps.map(\.name)
            let downloads = [environment.home + "/Downloads", environment.home + "/Desktop"].map {
                DownloadsScanner(folder: $0, neverTouch: neverTouch, installedApps: names, isIgnored: { [settings] in
                    settings.isIgnored($0)
                })
            }
            // What apps that went since the Helper noticed left behind stays offered, while it's still left over.
            let gone = goneLeftovers
            let found = await Task.detached(priority: .userInitiated) {
                var found = leftovers.scan(installed: installed, progress: { state.report($0, $1) },
                                           shouldStop: { state.isStopping })
                let stillGone = gone.compactMap { group -> ResultGroup? in
                    var group = group
                    group.items.removeAll { !leftovers.stillLeftOver($0.path, installed: installed, goneApp: true) }
                    return group.items.isEmpty ? nil : group
                }
                found.groups = LeftoverFinder.merge(stillGone, into: found.groups)
                let scans = downloads.map { $0.scan(shouldStop: { state.isStopping }) }
                if let installers = LeftoverRemoval.installers(scans) { found.groups.append(installers) }
                found.isPartial = state.isStopping
                return found
            }.value
            goneLeftovers = found.groups.filter { $0.id.hasPrefix(LeftoverFinder.goneGroup) }
            results[.leftovers] = found
        }
        watching.cancel()
        end()
        return HelperReply(snapshot: snapshot, apps: look.inventory)
    }

    /// Uninstalls or resets an app, quitting it first, as one piece of work with a report and an Activity entry.
    func uninstall(_ choice: AppChoice) async -> HelperReply {
        guard work == nil else { return HelperReply(error: Self.busyReason) }
        guard let record = appRecords[choice.app], let found = appFiles[choice.app],
              let listed = apps?.app(choice.app) else { return HelperReply(error: Self.staleAppReason) }
        if let refusal = listed.refusal { return HelperReply(error: refusal) }
        let state = begin([.uninstaller], .cleaning)
        let watching = watch(state)
        // It has to quit first, with whatever it carries; it's asked, the way quitting it would.
        let ids = Set(record.bundle.allIDs)
        let open = NSWorkspace.shared.runningApplications.filter { ids.contains($0.bundleIdentifier ?? "") }
        for app in open { app.terminate() }
        var waited = 0
        while open.contains(where: { !$0.isTerminated }), waited < 40 {
            try? await Task.sleep(for: .milliseconds(250))
            waited += 1
        }
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let tool = HelperDelegate.app.appendingPathComponent("Contents/Helpers/tidypaws-admin").path
        let removal = AppRemoval(finder: appFileFinder(),
                                 remover: Remover(neverTouch: neverTouch, trash: FinderTrash.moveFallingBack(environment: environment)),
                                 admin: { [environment] in
                                     try AdminBatch.run($0, tool: tool, runner: .system(environment: environment))
                                 },
                                 runner: .system(environment: environment))
        let claims = appClaims, ledger = ledger
        let outcome = await Task.detached(priority: .userInitiated) {
            Result {
                try removal.remove(record.bundle, signing: record.signing, cask: record.cask, claims: claims, found: found,
                                   chosen: choice.items, keepApp: choice.keepApp, isRunning: { running.contains($0) },
                                   ledger: ledger, progress: { state.report($0, $1) })
            }
        }.value
        watching.cancel()
        revision += 1
        // The list moves on: the app gone, or its files measured again.
        if Walker.Item.at(record.bundle.path) == nil {
            apps?.apps.removeAll { $0.path == choice.app }
            appRecords[choice.app] = nil
            appFiles[choice.app] = nil
        } else {
            let finder = appFileFinder()
            let again = await Task.detached(priority: .userInitiated) {
                AppLook.measure(record, finder: finder, claims: claims, running: running)
            }.value
            if let index = apps?.apps.firstIndex(where: { $0.path == choice.app }) { apps?.apps[index] = again.app }
            appFiles[choice.app] = again.files
        }
        if apps != nil { apps?.scannedAt = Date() }
        end()
        switch outcome {
        case let .success(report):
            cleaned = report
            changed()
            return HelperReply(snapshot: snapshot, cleaned: report, apps: apps)
        case let .failure(error):
            return HelperReply(error: error.localizedDescription, snapshot: snapshot, apps: apps)
        }
    }
}

/// Apps that come and go between looks: the app watcher's changes, and what an app that went left behind.
extension HelperCore {
    /// What a notice says about an app that's gone.
    struct GoneApp {
        var name: String
        var bytes: Int64
    }

    /// Reads which apps are on the Mac without measuring anything, when there hasn't been a look yet: what the app
    /// watcher compares with.
    func readAppsIfNeeded() async {
        guard appRecords.isEmpty, work == nil else { return }
        let finder = appFileFinder()
        let read = await Task.detached(priority: .utility) { AppLook.records(finder: finder) }.value
        guard appRecords.isEmpty else { return }
        appRecords = read.records
        appClaims = read.claims
    }

    /// Compares the apps on the Mac with the last look: an app that's new joins it, and an app that went is offered in
    /// Leftovers with what it left behind, even what changed lately, since it was there until now. An app that moved or
    /// was replaced by a newer copy isn't gone. Nil while other work is under way, to be asked again after.
    func noticeAppChanges() async -> [GoneApp]? {
        guard work == nil else { return nil }
        guard !appRecords.isEmpty else { return [] }
        let finder = appFileFinder(), known = appRecords, claims = appClaims, measuring = apps != nil
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let change = await Task.detached(priority: .utility) {
            AppLook.changes(known: known, finder: finder, claims: claims, measuring: measuring, running: running)
        }.value
        guard work == nil else { return nil }
        guard !change.gone.isEmpty || !change.added.isEmpty else { return [] }
        var told: [GoneApp] = []
        for (record, groups) in change.gone {
            let path = record.bundle.path
            appRecords[path] = nil
            appFiles[path] = nil
            apps?.apps.removeAll { $0.path == path }
            let ids = Set(groups.map(\.id))
            goneLeftovers.removeAll { ids.contains($0.id) }
            goneLeftovers += groups
            let bytes = groups.reduce(0) { $0 + $1.selectedBytes }
            if bytes > 0 { told.append(GoneApp(name: record.bundle.title, bytes: bytes)) }
        }
        for added in change.added {
            appRecords[added.record.bundle.path] = added.record
            if let measured = added.measured {
                apps?.apps.removeAll { $0.path == added.record.bundle.path }
                apps?.apps.append(measured.app)
                appFiles[added.record.bundle.path] = measured.files
            }
        }
        appClaims = AppLook.claims(of: Array(appRecords.values), finder: finder)
        if apps != nil { apps?.scannedAt = Date() }
        if !change.gone.isEmpty {
            var leftovers = results[.leftovers] ?? ToolResults(tool: .leftovers)
            leftovers.groups = LeftoverFinder.merge(goneLeftovers,
                                                    into: leftovers.groups.filter { !$0.id.hasPrefix(LeftoverFinder.goneGroup) })
            leftovers.scannedAt = Date()
            results[.leftovers] = leftovers
        }
        revision += 1
        changed()
        return told
    }
}

/// The look at every app, off the main thread.
nonisolated enum AppLook {
    /// Whether Launch Services knows of an app with this bundle ID that's still there, outside any Trash.
    static func isRegistered(_ bundleID: String) -> Bool {
        guard let urls = LSCopyApplicationURLsForBundleIdentifier(bundleID as CFString, nil)?.takeRetainedValue() as? [URL]
        else { return false }
        return urls.contains { url in
            !url.pathComponents.contains { $0 == ".Trash" || $0 == ".Trashes" }
                && FileManager.default.fileExists(atPath: url.path)
        }
    }

    struct Found: Sendable {
        var inventory: AppInventory
        var records: [String: AppRecord]
        var claims: AppClaims
        var files: [String: ToolResults]
    }

    /// Every app on the Mac, read but not measured, and what they lay claim to.
    static func records(finder: AppFileFinder, unreadable: inout [String], known: [String: AppRecord] = [:],
                        shouldStop: () -> Bool = { false }) -> [String: AppRecord] {
        let paths = AppFinder(environment: finder.environment).bundles(unreadable: &unreadable)
        let casks = Caskroom.apps()
        var records: [String: AppRecord] = [:]
        for path in paths {
            if shouldStop() { break }
            if let record = known[path] {
                records[path] = record
                continue
            }
            guard let bundle = AppBundle.read(path) else { continue }
            records[path] = AppRecord(bundle: bundle, signing: bundle.signing, cask: casks[bundle.fileName + ".app"])
        }
        return records
    }

    static func records(finder: AppFileFinder) -> (records: [String: AppRecord], claims: AppClaims) {
        var unreadable: [String] = []
        let records = Self.records(finder: finder, unreadable: &unreadable)
        return (records, Self.claims(of: Array(records.values), finder: finder))
    }

    static func claims(of records: [AppRecord], finder: AppFileFinder) -> AppClaims {
        var claims = AppClaims()
        for record in records {
            claims.add(record.bundle, signing: record.signing,
                       casks: Array(finder.casks.casks(forApp: record.bundle.fileName + ".app", token: record.cask).prefix(1)))
        }
        return claims
    }

    /// What changed since apps were last read: apps that are new, measured when the list is shown, and apps that went,
    /// with what each left behind as Leftovers offers it. An app whose bundle ID is still on the Mac moved or was
    /// replaced, so it isn't gone.
    struct Changes: Sendable {
        var gone: [(record: AppRecord, groups: [ResultGroup])] = []
        var added: [(record: AppRecord, measured: (app: InstalledApp, files: ToolResults)?)] = []
    }

    static func changes(known: [String: AppRecord], finder: AppFileFinder, claims: AppClaims, measuring: Bool,
                        running: Set<String>) -> Changes {
        var unreadable: [String] = []
        let now = Self.records(finder: finder, unreadable: &unreadable, known: known)
        // A folder that couldn't be read says nothing about what went from it.
        let unsure = unreadable
        var changes = Changes()
        let ids = Set(now.values.map { $0.bundle.bundleID.lowercased() })
        let removal = AppRemoval(finder: finder, remover: Remover(neverTouch: finder.neverTouch))
        for (path, record) in known where now[path] == nil && Walker.Item.at(path) == nil {
            if unsure.contains(where: { path.hasPrefix($0 + "/") }) { continue }
            if ids.contains(record.bundle.bundleID.lowercased()) || isRegistered(record.bundle.bundleID) { continue }
            let files = finder.files(of: record.bundle, signing: record.signing, cask: record.cask, claims: claims)
                .filter { $0.kind != .app }
            let found = removal.results(for: record.bundle, files: files)
            changes.gone.append((record, LeftoverFinder.groups(forGone: record.bundle.title, found: found)))
        }
        let all = Self.claims(of: Array(now.values), finder: finder)
        for (path, record) in now where known[path] == nil {
            changes.added.append((record, measuring ? measure(record, finder: finder, claims: all, running: running) : nil))
        }
        return changes
    }

    static func run(finder: AppFileFinder, running: Set<String>, state: WorkState) -> Found {
        var unreadable: [String] = []
        let records = Self.records(finder: finder, unreadable: &unreadable, shouldStop: { state.isStopping })
        let claims = Self.claims(of: Array(records.values), finder: finder)
        var apps: [InstalledApp] = []
        var files: [String: ToolResults] = [:]
        var total: Int64 = 0
        for path in records.keys.sorted() {
            if state.isStopping { break }
            guard let record = records[path] else { continue }
            state.report(path, total)
            let measured = measure(record, finder: finder, claims: claims, running: running)
            apps.append(measured.app)
            files[path] = measured.files
            total += measured.app.size
        }
        return Found(inventory: AppInventory(apps: apps, unreadable: unreadable, isPartial: state.isStopping),
                     records: records, claims: claims, files: files)
    }

    /// One app, with what it keeps around the Mac measured.
    static func measure(_ record: AppRecord, finder: AppFileFinder, claims: AppClaims,
                        running: Set<String>) -> (app: InstalledApp, files: ToolResults) {
        let bundle = record.bundle
        let removal = AppRemoval(finder: finder, remover: Remover(neverTouch: finder.neverTouch))
        let found = removal.results(for: bundle, files: finder.files(of: bundle, signing: record.signing,
                                                                     cask: record.cask, claims: claims))
        let appItem = found.groups.first { $0.id == AppFileKind.app.rawValue }?.items.first
        let filesBytes = found.groups.filter { $0.id != AppFileKind.app.rawValue }.flatMap(\.items).filter(\.selected)
            .reduce(0) { $0 + $1.bytes }
        let app = InstalledApp(path: bundle.path, bundleID: bundle.bundleID, name: bundle.title, version: bundle.version,
                               vendor: record.signing.vendor,
                               source: AppFinder.source(of: bundle.path, cask: record.cask), cask: record.cask,
                               lastUsed: bundle.lastUsed, isIntelOnly: bundle.isIntelOnly,
                               isRunning: bundle.allIDs.contains(where: running.contains),
                               appBytes: appItem?.bytes ?? 0,
                               appSize: appItem.map { $0.allocated ?? $0.bytes } ?? space(of: bundle.path),
                               filesBytes: filesBytes,
                               refusal: refusal(bundle, removable: appItem != nil,
                                                kept: finder.neverTouch.reason(for: bundle.path)))
        return (app, found)
    }

    /// The space an app TidyPaws doesn't offer to remove takes, shown all the same.
    static func space(of path: String) -> Int64 {
        var tally = SpaceTally()
        Walker().walk(path) { item in
            if item.kind != .folder { tally.add(item) }
            return .goOn
        }
        return tally.allocated
    }

    /// Why TidyPaws leaves an app to something else, if it does.
    static func refusal(_ bundle: AppBundle, removable: Bool, kept: String?) -> String? {
        if bundle.bundleID == TidyIdentifiers.app { return "Use Help ▸ Uninstall TidyPaws…, which removes all of it." }
        if bundle.bundleID.hasPrefix("com.pugglesoft.") {
            return "PuggleSoft apps remove themselves with everything they keep: use Help ▸ Uninstall in \(bundle.title)."
        }
        if removable { return nil }
        // Password managers and the like: what they keep is never TidyPaws' to remove, so neither are they.
        if let kept, kept != NeverTouch.systemReason {
            return "TidyPaws leaves this app alone. \(kept) To remove it, use its own uninstaller, or drag it to the Trash in Finder."
        }
        return "macOS keeps this app, so TidyPaws doesn’t remove it."
    }
}

/// Moves an app to the Trash through Finder when macOS won't let TidyPaws do it itself: an app installed by someone
/// else, or one App Management protects. Finder asks for a password itself when it needs one.
nonisolated enum FinderTrash {
    static let script = """
        on run argv
            tell application "Finder" to set trashed to delete (POSIX file (item 1 of argv) as alias)
            return POSIX path of (trashed as alias)
        end run
        """

    static let refusedReason = "macOS didn’t let TidyPaws or Finder move it to the Trash. Allow TidyPaws Helper in System Settings ▸ Privacy & Security ▸ App Management, then try again."

    /// FileManager's Trash, then Finder's for an app.
    static func moveFallingBack(environment: PathEnvironment) -> @Sendable (URL) throws -> URL? {
        let runner = CommandRunner.system(environment: environment)
        return { url in
            do {
                return try Remover.moveToTrash(url)
            } catch {
                guard url.pathExtension == "app" else { throw error }
                let result = runner.run(ToolCommand(program: "/usr/bin/osascript", arguments: ["-e", script, url.path],
                                                    timeout: 300))
                let landed = result.output.trimmingCharacters(in: .whitespacesAndNewlines)
                guard result.succeeded, landed.hasPrefix("/") else {
                    throw CocoaError(.fileWriteNoPermission, userInfo: [NSLocalizedDescriptionKey: refusedReason])
                }
                return URL(fileURLWithPath: landed)
            }
        }
    }
}
