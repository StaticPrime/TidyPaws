import AppKit
import CoreServices
import os
import TidyPawsKit

/// What TidyPaws Helper knows and does: the scans, the clean-ups, the Activity record and the person's settings. The
/// window and the `tidypaws` command only ever ask it.
@MainActor
final class HelperCore {
    private(set) var settings: TidySettings
    private(set) var access = AccessState()
    /// The scan or clean-up under way.
    var work: WorkProgress?
    /// The clean-up that last ended, until it's closed.
    var cleaned: CleanReport?
    /// Goes up whenever Activity changes.
    var revision = 0
    var updateAvailable: String? { didSet { if updateAvailable != oldValue { onChange() } } }
    /// The menu bar monitor's verdict on the Mac, for the window's Deep Clean.
    var health: HealthVerdict? { didSet { if health != oldValue { onChange() } } }
    var onChange: () -> Void = {}
    var checkForAppUpdates: () -> Void = {}

    var results: [Tool: ToolResults] = [:]
    /// The last look at the apps, and what the Helper keeps of it to uninstall from.
    var apps: AppInventory?
    var appRecords: [String: AppRecord] = [:]
    var appClaims = AppClaims()
    var appFiles: [String: ToolResults] = [:]
    /// Which apps packages installed, and when the receipts last changed as it was made.
    var receiptIndex: (changed: Date?, index: ReceiptIndex)?
    /// What apps that went since the last look left behind, as the app watcher found it.
    var goneLeftovers: [ResultGroup] = []
    /// The last check for app updates.
    var appUpdates: AppUpdates?
    /// What Clutter's last scans keep for later.
    var clutter = ClutterState()
    /// The last Space Map walk, whole, and summed up for the window.
    var spaceTree: SizeTree?
    var spaceMap: SpaceMapSummary?
    /// The last measure of the cloud folders.
    var cloud: [CloudFolderReport]?
    var cloudMeasuredAt: Date?
    /// Speed's last look, and when it last looked or changed something.
    var speed: SpeedReport?
    var speedAt: Date?
    /// Privacy's last finds, whole, which the window chooses from by id.
    var privacyFinds: [PrivacyFind] = []
    /// Where the Helper keeps its records and settings.
    let supportFolder: URL
    private var running: WorkState?
    let book: RuleBook?
    /// Why nothing can be removed: TidyPaws fails closed when its rules or the Ignore List can't be read.
    private let rulesProblem: String?
    private var settingsProblem: String?
    let environment: PathEnvironment
    let neverTouch: NeverTouch
    let ledger: Ledger
    private let settingsFile: URL
    private let log = Logger(subsystem: TidyIdentifiers.helper, category: "Core")

    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    static let busyReason = "TidyPaws is busy with something else. Try again once it’s done."
    static let staleReason = "That scan is no longer there to clean from. Scan again, then clean."

    init(folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        supportFolder = folder
        ledger = try Ledger(file: folder.appendingPathComponent("TidyPaws.sqlite"))
        settingsFile = folder.appendingPathComponent("Settings.json")
        if let data = try? Data(contentsOf: settingsFile) {
            if let saved = try? JSONDecoder().decode(TidySettings.self, from: data) {
                settings = saved
            } else {
                settings = TidySettings()
                settingsProblem = "TidyPaws’ settings, with its Ignore List, couldn’t be read, so it won’t remove anything until they’re saved again in Settings."
            }
        } else {
            settings = TidySettings()
        }
        let environment = PathEnvironment.current()
        self.environment = environment
        neverTouch = NeverTouch(home: environment.home, appBundles: [HelperDelegate.app.path],
                                extraFolders: environment.folders)
        do {
            book = try RuleBook.bundled(environment: environment, neverTouch: neverTouch)
            rulesProblem = nil
        } catch {
            book = nil
            rulesProblem = error.localizedDescription
        }
    }

    var isWorking: Bool { work != nil }

    /// Why nothing may be removed now, if nothing may: TidyPaws fails closed.
    var cleaningProblem: String? { rulesProblem ?? settingsProblem }

    var snapshot: HelperSnapshot {
        HelperSnapshot(version: Self.version, access: access, settings: settings, work: work,
                       summaries: Tool.allCases.compactMap { results[$0]?.summary }, cleaned: cleaned,
                       revision: revision, updateAvailable: updateAvailable, rulesProblem: rulesProblem ?? settingsProblem,
                       appsScannedAt: apps?.scannedAt, appUpdatesAt: appUpdates?.checkedAt,
                       appUpdateCount: appUpdates?.candidates.count, spaceMap: spaceMap, cloudMeasuredAt: cloudMeasuredAt,
                       speedAt: speedAt, health: health)
    }

    func start() {
        if let rulesProblem { log.fault("\(rulesProblem, privacy: .public)") }
        refreshAccess()
    }

    /// Looks again at what macOS lets TidyPaws see: the person may have changed it in System Settings.
    func refreshAccess() {
        let now = book.map { Access.check(book: $0, environment: environment) }
            ?? AccessState(fullDiskAccess: Access.hasFullDiskAccess(home: environment.home))
        if now != access {
            access = now
            onChange()
        }
    }

    func changed() { onChange() }

    // MARK: Commands

    func handle(_ command: HelperCommand) async -> HelperReply {
        switch command {
        case .watch:
            return HelperReply(snapshot: snapshot)
        case .checkAccess:
            refreshAccess()
            return HelperReply(snapshot: snapshot)
        case let .scan(tools):
            return await scan(tools)
        case .stop:
            running?.stop()
            work?.stopping = true
            changed()
            return HelperReply(snapshot: snapshot)
        case let .results(tool):
            return HelperReply(snapshot: snapshot, results: results[tool])
        case let .clean(choices):
            return await clean(choices)
        case let .dismiss(tools):
            for tool in tools { results[tool] = nil }
            if let report = cleaned, report.tools.contains(where: tools.contains) { cleaned = nil }
            changed()
            return HelperReply(snapshot: snapshot)
        case .activity:
            do {
                return try HelperReply(activity: ledger.page())
            } catch {
                return HelperReply(error: error.localizedDescription)
            }
        case let .putBack(ids):
            do {
                let skipped = try ledger.putBack(ids)
                revision += 1
                changed()
                let reason = skipped.isEmpty ? nil
                    : skipped.map { "\(($0.path as NSString).lastPathComponent): \($0.reason)" }.joined(separator: "\n")
                return HelperReply(error: reason, snapshot: snapshot)
            } catch {
                return HelperReply(error: error.localizedDescription)
            }
        case let .change(new):
            return change(new)
        case .checkForUpdates:
            checkForAppUpdates()
            return HelperReply(snapshot: snapshot)
        case .scanApps:
            return await scanApps()
        case .apps:
            return HelperReply(snapshot: snapshot, apps: apps)
        case let .appFiles(path):
            return HelperReply(snapshot: snapshot, results: appFiles[path])
        case let .uninstall(choice):
            return await uninstall(choice)
        case .checkAppUpdates:
            return await checkAppUpdates()
        case .appUpdates:
            return HelperReply(snapshot: snapshot, appUpdates: appUpdates)
        case let .installAppUpdates(paths):
            return await installAppUpdates(paths)
        case let .groupLargeFiles(grouping):
            return groupLargeFiles(grouping)
        case let .matchSimilarImages(level):
            return matchSimilarImages(level)
        case let .mapSpace(path):
            return await mapSpace(path)
        case let .spaceLevel(path):
            return spaceLevel(path)
        case let .trashFromSpaceMap(paths):
            return await trashFromSpaceMap(paths)
        case .closeSpaceMap:
            return closeSpaceMap()
        case .measureCloud:
            return await measureCloud()
        case .cloudFolders:
            return HelperReply(snapshot: snapshot, cloud: cloud)
        case let .removeCloudDownloads(paths):
            return await removeCloudDownloads(paths)
        case let .trashCloudFiles(paths):
            return await trashCloudFiles(paths)
        case .lookAtSpeed:
            return await lookAtSpeed()
        case .speed:
            return HelperReply(snapshot: snapshot, speed: speed)
        case let .runMaintenance(tasks):
            return await runMaintenance(tasks)
        case let .changeBackgroundItem(path, action):
            return await changeBackgroundItem(path, action)
        case let .deleteSnapshots(stamps):
            return await deleteSnapshots(stamps)
        case .quit:
            guard work == nil else { return HelperReply(error: Self.busyReason) }
            // Once the answer is on its way.
            Task {
                try? await Task.sleep(for: .milliseconds(200))
                NSApp.terminate(nil)
            }
            return HelperReply()
        }
    }

    func change(_ new: TidySettings) -> HelperReply {
        do {
            let data = try JSONEncoder().encode(new)
            try data.write(to: settingsFile, options: .atomic)
            chmod(settingsFile.path, 0o600)
        } catch {
            return HelperReply(error: "TidyPaws couldn’t save its settings (\(error.localizedDescription)).")
        }
        settings = new
        settingsProblem = nil
        changed()
        return HelperReply(snapshot: snapshot)
    }

    // MARK: Scanning and cleaning

    /// The tools asked for, once each, in the order the window lists them.
    private static func ordered(_ tools: [Tool]) -> [Tool] { Tool.allCases.filter(tools.contains) }

    /// Scans with each tool in turn, as one piece of work: the window shows one scan, and Stop ends all of it.
    /// Tidy Up's tools need the rules; Clutter's look at the person's own files, and Privacy at what browsers and macOS
    /// keep, and don't.
    private func scan(_ tools: [Tool]) async -> HelperReply {
        let tools = Self.ordered(tools).filter { $0.usesRules || Tool.clutter.contains($0) || $0 == .privacy }
        guard work == nil else { return HelperReply(error: Self.busyReason) }
        let scanner = makeScanner()
        if scanner == nil, tools.contains(where: \.usesRules) { return HelperReply(error: rulesProblem) }
        guard !tools.isEmpty else { return HelperReply(snapshot: snapshot, found: []) }
        // What these tools found before is out of date once they look again.
        for tool in tools { results[tool] = nil }
        let state = begin(tools, .scanning)
        let watching = watch(state)
        var found: [ToolResults] = []
        for tool in tools {
            if state.isStopping { break }
            work?.tool = tool
            changed()
            let before = found.reduce(0) { $0 + $1.bytes }
            let results: ToolResults
            if let scanner, tool.usesRules {
                results = await Task.detached(priority: .userInitiated) {
                    scanner.scan(tool, progress: { state.report($0, before + $1) }, shouldStop: { state.isStopping })
                }.value
            } else if tool == .privacy {
                results = await privacyScan(state: state, before: before)
            } else {
                results = await clutterScan(tool, state: state, before: before)
            }
            self.results[tool] = results
            found.append(results)
        }
        watching.cancel()
        end()
        refreshAccess()
        return HelperReply(snapshot: snapshot, found: found)
    }

    /// A scheduled scan: every Tidy Up tool, as a dry run, keeping what's found for the window as a scan from it would.
    /// Nil when something else is under way.
    func scanOnSchedule() async -> [ToolResults]? {
        guard work == nil else { return nil }
        return await scan(Tool.tidyUp).found
    }

    /// Removes what was chosen from each tool's last scan, tool by tool, as one piece of work with one report. Each
    /// tool's clean-up is its own entry in Activity.
    private func clean(_ choices: [CleanChoice]) async -> HelperReply {
        guard work == nil else { return HelperReply(error: Self.busyReason) }
        if let problem = rulesProblem ?? settingsProblem { return HelperReply(error: problem) }
        var chosen: [Tool: [String]] = [:]
        var sharing: Set<Tool> = []
        for choice in choices where !choice.items.isEmpty {
            chosen[choice.tool, default: []] += choice.items
            if choice.sharesSpace { sharing.insert(choice.tool) }
        }
        let tools = Self.ordered(Array(chosen.keys))
        var picked: [(found: ToolResults, items: [String])] = []
        for tool in tools {
            guard let found = results[tool] else { return HelperReply(error: Self.staleReason) }
            picked.append((found, chosen[tool] ?? []))
        }
        guard !picked.isEmpty, let scanner = makeScanner() else { return HelperReply(snapshot: snapshot) }
        let tool = HelperDelegate.app.appendingPathComponent("Contents/Helpers/tidypaws-admin").path
        let cleaner = RuleCleaner(scanner: scanner, remover: Remover(neverTouch: neverTouch),
                                  admin: { [environment] in
                                      try AdminBatch.run($0, tool: tool, runner: .system(environment: environment))
                                  })
        let ledger = ledger
        let state = begin(tools, .cleaning)
        let watching = watch(state)
        var report: CleanReport?
        var failure: Error?
        for (found, items) in picked {
            if state.isStopping { break }
            work?.tool = found.tool
            changed()
            let before = report.map { $0.freed + $0.trashedBytes } ?? 0
            let leftovers = found.tool == .leftovers ? leftoverRemoval() : nil
            let clutter = Tool.clutter.contains(found.tool) ? clutterRemoval() : nil
            let similar = found.tool == .similarImages ? self.clutter.similar : nil
            let privacy = found.tool == .privacy ? privacyClearing(items) : nil
            let sharesSpace = sharing.contains(found.tool)
            let installed = installedClaims()
            let outcome = await Task.detached(priority: .userInitiated) {
                Result {
                    if let privacy {
                        return try PrivacyResults.clear(privacy.finds, with: privacy.cleaner, ledger: ledger,
                                                        progress: { state.report($0, before + $1) },
                                                        shouldStop: { state.isStopping })
                    }
                    if let clutter {
                        return try clutter.remove(found, chosen: items, sharingSpace: sharesSpace, similar: similar,
                                                  ledger: ledger,
                                                  progress: { state.report($0, before + $1) },
                                                  shouldStop: { state.isStopping })
                    }
                    if let leftovers {
                        return try leftovers.remove(found, chosen: items, installed: installed, ledger: ledger,
                                                    progress: { state.report($0, before + $1) },
                                                    shouldStop: { state.isStopping })
                    }
                    return try cleaner.clean(found, chosen: items, ledger: ledger, progress: { state.report($0, before + $1) },
                                             shouldStop: { state.isStopping })
                }
            }.value
            switch outcome {
            case let .success(one):
                if report == nil { report = one } else { report?.add(one) }
            case let .failure(error):
                failure = error
            }
            if failure != nil { break }
        }
        watching.cancel()
        // What was found is out of date now: the next look is a new scan.
        for tool in tools { results[tool] = nil }
        revision += 1
        end()
        if let report {
            cleaned = report
            log.info("Cleaned \(report.freed) bytes, \(report.skipped.count) skipped")
        }
        if let failure { return HelperReply(error: failure.localizedDescription, snapshot: snapshot, cleaned: report) }
        return HelperReply(snapshot: snapshot, cleaned: report)
    }

    private func makeScanner() -> RuleScanner? {
        guard let book else { return nil }
        // Asked now, on the main thread: the scan runs on another.
        var running: [String: String] = [:]
        for app in NSWorkspace.shared.runningApplications {
            if let id = app.bundleIdentifier { running[id] = app.localizedName ?? id }
        }
        let open = running
        // Without Full Disk Access, macOS would ask the person about both.
        let full = Access.hasFullDiskAccess(home: environment.home)
        return RuleScanner(book: book, environment: environment, neverTouch: neverTouch, settings: settings,
                           isRunning: { open[$0] != nil }, appName: { open[$0] ?? Self.installedName($0) },
                           tools: .onThisMac(environment: environment),
                           readsAppContainers: full, readsPersonalFolders: full)
    }

    /// An installed app's name, from Launch Services.
    nonisolated static func installedName(_ bundleID: String) -> String? {
        guard let urls = LSCopyApplicationURLsForBundleIdentifier(bundleID as CFString, nil)?.takeRetainedValue()
            as? [URL], let app = urls.first else { return nil }
        return FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
    }

    func begin(_ tools: [Tool], _ kind: WorkProgress.Kind) -> WorkState {
        let state = WorkState()
        running = state
        work = WorkProgress(tool: tools[0], tools: tools, kind: kind)
        cleaned = nil
        changed()
        return state
    }

    func end() {
        running = nil
        work = nil
        changed()
    }

    /// Shows how the work is getting on, ten times a second.
    func watch(_ state: WorkState) -> Task<Void, Never> {
        Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(100))
                guard let self, var now = work else { return }
                let (current, bytes) = state.latest
                now.current = current
                now.bytes = bytes
                now.stopping = state.isStopping
                if now != work {
                    work = now
                    changed()
                }
            }
        }
    }
}

/// Where the work running off the main thread says how it's getting on, and hears that it's to stop.
nonisolated final class WorkState: @unchecked Sendable {
    private let lock = NSLock()
    private var stopping = false
    private var current = ""
    private var bytes: Int64 = 0

    var isStopping: Bool { lock.withLock { stopping } }
    var latest: (String, Int64) { lock.withLock { (current, bytes) } }

    func stop() { lock.withLock { stopping = true } }

    func report(_ path: String, _ bytes: Int64) {
        lock.withLock {
            current = path
            self.bytes = bytes
        }
    }
}
