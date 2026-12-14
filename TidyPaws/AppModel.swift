import AppKit
import Observation
import os
import PuggleLink
import TidyPawsKit

/// What the window shows, as TidyPaws Helper tells it, and what it asks the Helper to do.
@Observable
@MainActor
final class AppModel {
    enum Page: String, CaseIterable, Identifiable {
        case deepClean, tidyUp, speed, applications, clutter, spaceMap, cloudFolders, privacy, tools, activity

        var id: Self { self }

        var title: String {
            switch self {
            case .deepClean: "Deep Clean"
            case .tidyUp: "Tidy Up"
            case .speed: "Speed"
            case .applications: "Applications"
            case .clutter: "Clutter"
            case .spaceMap: "Space Map"
            case .cloudFolders: "Cloud Folders"
            case .privacy: "Privacy"
            case .tools: "Tools"
            case .activity: "Activity"
            }
        }

        /// The system symbol for a section in the sidebar; nil for Tidy Up, whose broom sweeping is drawn (`SweepingBroom`)
        /// because the system's symbols have no broom.
        var symbol: String? {
            switch self {
            case .deepClean: "wand.and.stars"
            case .tidyUp: nil
            case .speed: "gauge.with.dots.needle.67percent"
            case .applications: "square.grid.2x2.fill"
            case .clutter: "tray.full.fill"
            case .spaceMap: "circle.hexagongrid.fill"
            case .cloudFolders: "icloud.fill"
            case .privacy: "hand.raised.fill"
            case .tools: "wrench.adjustable.fill"
            case .activity: "clock.arrow.circlepath"
            }
        }

        /// What a section is for, as its landing page says.
        var purpose: String {
            switch self {
            case .deepClean: "Look over your whole Mac at once, and clean what’s safe in one go."
            case .tidyUp: "Clear out what apps leave lying around, and get the space back."
            case .speed: "Run the maintenance that fixes what’s slow, choose what starts by itself, and quit the apps using the most."
            case .applications: "See every app with everything it keeps around your Mac, and remove the ones you no longer use."
            case .clutter: "Find big files you’ve forgotten, copies of the same file, pictures that look alike, and what’s piled up in Downloads."
            case .spaceMap: "See what takes the space on a disk, folder by folder, and move what you don’t need to the Trash."
            case .cloudFolders: "See how much of iCloud Drive and your other cloud folders is kept on this Mac, and free the space without deleting anything."
            case .privacy: "Clear what browsers keep of the websites you visit, and what macOS remembers of what you’ve opened."
            case .tools: "Every TidyPaws tool in one place. Star the ones you use most to keep them at the top."
            case .activity: "What TidyPaws has removed, and what it can put back."
            }
        }

        /// The tools a section scans with, together.
        var tools: [Tool] {
            switch self {
            case .deepClean: Tool.tidyUp + [.downloads]
            case .tidyUp: Tool.tidyUp
            case .speed: Tool.speed
            case .applications: [.uninstaller, .leftovers]
            case .clutter: Tool.clutter
            case .spaceMap: [.spaceMap]
            case .cloudFolders: [.cloudFolders]
            case .privacy: [.privacy]
            case .tools, .activity: []
            }
        }
    }

    /// A clean-up waiting to be confirmed: what's ticked in these tools.
    struct CleanUp: Identifiable, Equatable {
        var tools: [Tool]
        /// Duplicates' Keep Both, Free the Space: each ticked copy shares the space of the copy that stays.
        var sharesSpace = false
        var id: String { tools.map(\.rawValue).joined(separator: ",") + (sharesSpace ? "#share" : "") }
    }

    /// An uninstall or a reset waiting to be confirmed.
    struct AppRemovalChoice: Identifiable, Equatable {
        var app: InstalledApp
        /// A reset: the app stays, and only what it keeps goes.
        var keepApp: Bool
        var id: String { app.path + (keepApp ? "#reset" : "") }
    }

    enum SettingsTab: String, CaseIterable { case general, menuBar, integrations, ignoreList }

    var page = Page.deepClean
    var settingsTab = SettingsTab.general
    /// Set to have the window open Settings.
    var wantsSettings = false
    private(set) var snapshot: HelperSnapshot?
    /// Each tool's last scan, read whole from the Helper.
    private(set) var results: [Tool: ToolResults] = [:]
    /// What's ticked, by item id: to begin with, what the scan ticked itself.
    private(set) var chosen: [Tool: Set<String>] = [:]
    private(set) var activity = ActivityPage()
    private(set) var helper = HelperRegistration.State.enabled
    /// Something that went wrong, to say once.
    var problem: String?
    var showsFullDiskAccess = false
    /// The clean-up waiting to be confirmed.
    var confirming: CleanUp?
    /// The tool whose scan is open to choose from, item by item.
    var reviewing: Tool?
    /// The last look at the apps, whole.
    private(set) var apps: AppInventory?
    /// What each app keeps around the Mac, read from the Helper as each is opened, by the app's path.
    private(set) var appFiles: [String: ToolResults] = [:]
    /// What's ticked of each app's files, by item id.
    private(set) var appChosen: [String: Set<String>] = [:]
    /// The app open in Applications, by path.
    var selectedApp: String?
    /// The uninstall or reset waiting to be confirmed.
    var removingApp: AppRemovalChoice?
    /// Which part of Applications is open.
    var appsSection = AppsSection.uninstaller
    /// The last check for app updates.
    private(set) var appUpdates: AppUpdates?
    /// How the updates asked for went, by app path, until the next check.
    private(set) var updateOutcomes: [String: UpdateOutcome] = [:]
    /// The updates waiting to be confirmed, for Update All.
    var confirmingUpdates: UpdateBatch?
    /// How Large & Old Files' finds are grouped.
    private(set) var largeFilesGrouping = LargeFilesScan.Grouping.kind
    /// The Space Map level shown, and what's chosen in the walk, by path.
    var spaceLevel: SpaceMapLevel?
    var spaceChosen: [String: SpaceMapEntry] = [:]
    /// Set to ask before moving what's chosen in Space Map to the Trash.
    var confirmingSpaceTrash = false
    /// The last measure of the cloud folders, the one open, and the files chosen in them, by path.
    var cloud: [CloudFolderReport]?
    var cloudFolder: String?
    var cloudChosen: Set<String> = []
    /// What's to be done with the chosen cloud files, waiting to be confirmed.
    var confirmingCloud: CloudAction?
    /// Speed's last look, and which of its parts is open.
    var speed: SpeedReport?
    var speedPart = Tool.maintenance
    /// The maintenance tasks and Time Machine snapshots ticked, by stamp.
    var maintenanceChosen: Set<MaintenanceTask> = []
    var snapshotsChosen: Set<String> = []
    /// How each maintenance task last run went, until Speed looks again.
    var maintained: [MaintenanceTask: MaintenanceOutcome] = [:]
    /// What's to be done in Speed, waiting to be confirmed.
    var confirmingSpeed: SpeedAction?
    /// The apps using the most, read every two seconds while Heavy Apps is open.
    var heavyApps: [HeavyApp]?
    var heavyOrder = HeavyOrder.memory
    /// HealthyPaws as last asked, for Deep Clean; nil until it has been.
    var protection: Protection?
    /// Whether TidyPaws works with HealthyPaws: the person's answer, given here or in HealthyPaws, whichever was later.
    var healthyPawsConsent = AppModel.savedHealthyPawsConsent()
    /// A Quick Scan being asked of HealthyPaws.
    var startingQuickScan = false
    @ObservationIgnored var askingHealthyPaws = false
    /// What's being looked for on Tools.
    var toolsSearch = ""

    enum AppsSection: Hashable { case uninstaller, updater }

    /// Updates to install together, once confirmed.
    struct UpdateBatch: Identifiable, Equatable {
        var candidates: [UpdateCandidate]
        var id: String { candidates.map(\.appPath).joined(separator: "|") }
    }

    let updater = AppUpdater()

    @ObservationIgnored private let connection = HelperConnection()
    @ObservationIgnored private var connecting: Task<Void, Never>?
    @ObservationIgnored private var seenRevision = -1
    @ObservationIgnored private var loading: Set<Tool> = []
    @ObservationIgnored private var loadingApps = false
    @ObservationIgnored private var loadingUpdates = false
    @ObservationIgnored private var loadingFiles: Set<String> = []
    @ObservationIgnored var loadingCloud = false
    @ObservationIgnored var seenSpaceRevision: (Date, Int)?
    @ObservationIgnored var seenCloud: Date?
    @ObservationIgnored var seenSpeed: Date?
    @ObservationIgnored var loadingSpeed = false
    @ObservationIgnored var processes = ProcessReader()
    /// Browser Tabs' last look, a browser at a time, the tabs ticked to close, by id, and whether it's looking now.
    var browserTabs: [BrowserTabsLook]?
    var tabsChosen: Set<String> = []
    var lookingAtTabs = false
    @ObservationIgnored private var restarted = false
    @ObservationIgnored private var accessRestart = Date.distantPast
    /// Uninstalling: the Helper is being taken out of macOS, so nothing opens it again.
    @ObservationIgnored private var leaving = false
    /// Whether the Helper's registration was made again this run, because the Helper never answered (see `connect`).
    @ObservationIgnored private var reregistered = false
    @ObservationIgnored private let log = Logger(subsystem: TidyIdentifiers.app, category: "Helper")
    /// Kept between runs: macOS may have the app quit and open again as Full Disk Access is given.
    private static let awaitingAccess = "awaitingFullDiskAccess"
    private static let fullDiskAccessPane =
        URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles")!
    private static let unreachable = "TidyPaws Helper isn’t answering. Quit TidyPaws and open it again."

    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    /// Whether TidyPaws has finished opening. The window waits, out of sight, for the splash screen and the update check
    /// (see `Opening`); a model made any other way (snapshots) is open from the start.
    private(set) var hasOpened = true
    /// Links that came while TidyPaws was still opening, followed once it has.
    @ObservationIgnored private var linksWhileOpening: [URL] = []

    /// As TidyPaws starts, before its window is made: the window waits for `finishOpening`.
    func beginOpening() {
        hasOpened = false
    }

    /// The splash screen is gone: the window comes forward, and the links that came meanwhile are followed.
    func finishOpening() {
        guard !hasOpened else { return }
        hasOpened = true
        let links = linksWhileOpening
        linksWhileOpening = []
        if !links.isEmpty { open(links) }
    }

    init() {
        connection.onSnapshot = { [weak self] in self?.take($0) }
        connection.onLost = { [weak self] in self?.connect(after: .seconds(1)) }
        updater.helperIsWorking = { [weak self] in await self?.isHelperWorking() ?? false }
    }

    var settings: TidySettings {
        get { snapshot?.settings ?? TidySettings() }
        set {
            // Settings are saved whole: before the Helper has said what's saved, a change would save the defaults over
            // them, Ignore List and schedule included.
            guard snapshot != nil else {
                problem = "TidyPaws Helper hasn’t answered yet, so that wasn’t saved. Try again in a moment."
                return
            }
            snapshot?.settings = newValue
            perform(.change(newValue))
        }
    }

    // MARK: Talking to the Helper

    func start() {
        helper = HelperRegistration.register()
        connect()
    }

    private func connect(after delay: Duration = .zero) {
        guard !leaving else { return }
        connecting?.cancel()
        connecting = Task { [weak self] in
            var wait = delay
            var failures = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: wait)
                guard let self, !Task.isCancelled else { return }
                if let reply = await connection.send(.watch), let snapshot = reply.snapshot {
                    helper = .enabled
                    let opening = self.snapshot == nil
                    take(snapshot)
                    if opening { restartForAccess() }
                    return
                }
                helper = HelperRegistration.register()
                failures += 1
                // Registered and switched on, yet never answering: macOS may be holding the Helper to another copy of
                // TidyPaws' signature (a debug build, the version before) and refusing to open this one's. Registering
                // again from this copy puts that right; once a run is enough.
                if failures >= 4, helper == .enabled, !reregistered, !leaving {
                    reregistered = true
                    log.error("TidyPaws Helper is registered but not answering: registering it again")
                    helper = await Task.detached { HelperRegistration.refresh() }.value
                }
                wait = .seconds(3)
            }
        }
    }

    /// Whether the Helper is in the middle of something, asked afresh for the updater: installing closes it. What it last
    /// said, if it doesn't answer. The answer isn't taken as the window's, which waits for `connect`.
    func isHelperWorking() async -> Bool {
        guard !leaving, let fresh = await connection.send(.watch)?.snapshot else { return snapshot?.work != nil }
        return fresh.work != nil
    }

    /// Asks again how things stand, as the window comes forward: Full Disk Access may have been given meanwhile.
    func refresh() {
        guard snapshot != nil, !leaving else { return }
        Task {
            if let snapshot = await connection.send(.checkAccess)?.snapshot {
                take(snapshot)
                restartForAccess()
            }
        }
    }

    private func take(_ new: HelperSnapshot) {
        snapshot = new
        // After an update, the Helper still running is the old one.
        if !restarted, !new.version.isEmpty, new.version != Self.version, new.work == nil {
            restarted = true
            restartHelper()
        }
        if new.revision != seenRevision {
            seenRevision = new.revision
            loadActivity()
        }
        for tool in Tool.allCases {
            if let summary = new.summary(tool) {
                if results[tool]?.scannedAt != summary.scannedAt { load(tool) }
            } else if new.work?.tools.contains(tool) != true {
                results[tool] = nil
                chosen[tool] = nil
            }
        }
        if let checked = new.appUpdatesAt, appUpdates?.checkedAt != checked { loadAppUpdates() }
        takeSpace(new)
        takeSpeed(new)
        if new.appsScannedAt == nil, new.work?.tools.contains(.uninstaller) != true {
            forgetApps()
        } else if let scanned = new.appsScannedAt, apps?.scannedAt != scanned {
            loadApps()
        }
        if !new.access.fullDiskAccess, !UserDefaults.standard.bool(forKey: "offeredFullDiskAccess") {
            UserDefaults.standard.set(true, forKey: "offeredFullDiskAccess")
            showsFullDiskAccess = true
        }
        if new.access.fullDiskAccess {
            showsFullDiskAccess = false
            stopAwaitingFullDiskAccess()
        }
    }

    /// Reads a tool's whole scan, which the snapshot only sums up.
    private func load(_ tool: Tool) {
        guard !loading.contains(tool), !leaving else { return }
        loading.insert(tool)
        Task {
            if let found = await connection.send(.results(tool))?.results { show(found) }
            loading.remove(tool)
        }
    }

    private func show(_ found: ToolResults) {
        guard results[found.tool]?.scannedAt != found.scannedAt else { return }
        results[found.tool] = found
        chosen[found.tool] = Set(found.groups.flatMap(\.items).filter(\.selected).map(\.id))
    }

    /// Reads the last look at the apps, which the snapshot only dates.
    private func loadApps() {
        guard !loadingApps, !leaving else { return }
        loadingApps = true
        Task {
            if let inventory = await connection.send(.apps)?.apps { show(inventory) }
            loadingApps = false
        }
    }

    private func show(_ inventory: AppInventory) {
        guard apps?.scannedAt != inventory.scannedAt else { return }
        let before = apps
        apps = inventory
        // What changed is read again; what didn't keeps its ticks.
        for app in inventory.apps where before?.app(app.path) != app { appFiles[app.path] = nil }
        let paths = Set(inventory.apps.map(\.path))
        appFiles = appFiles.filter { paths.contains($0.key) }
        appChosen = appChosen.filter { appFiles[$0.key] != nil }
        if let selectedApp, !paths.contains(selectedApp) { self.selectedApp = nil }
    }

    private func loadAppUpdates() {
        guard !loadingUpdates, !leaving else { return }
        loadingUpdates = true
        Task {
            if let updates = await connection.send(.appUpdates)?.appUpdates { appUpdates = updates }
            loadingUpdates = false
        }
    }

    // MARK: Updater

    /// Opens the Updater, checking for updates when there's been no check for a few hours: it goes online only when the
    /// person is looking.
    func openUpdater() {
        appsSection = .updater
        let stale = appUpdates.map { Date().timeIntervalSince($0.checkedAt) > 6 * 60 * 60 } ?? true
        if stale, snapshot?.work == nil { checkAppUpdates() }
    }

    func checkAppUpdates() {
        Task {
            if let updates = await send(.checkAppUpdates)?.appUpdates {
                appUpdates = updates
                updateOutcomes = [:]
            }
        }
    }

    /// Installs these updates in turn. One that only opens something (the App Store, or an app that updates itself)
    /// is opened here.
    func install(_ candidates: [UpdateCandidate]) {
        confirmingUpdates = nil
        let paths = candidates.map(\.appPath)
        guard !paths.isEmpty else { return }
        for path in paths { updateOutcomes[path] = nil }
        Task {
            guard let reply = await send(.installAppUpdates(paths)) else { return }
            if let updates = reply.appUpdates { appUpdates = updates }
            for outcome in reply.installed ?? [] { updateOutcomes[outcome.appPath] = outcome }
        }
    }

    /// Asks before installing every update TidyPaws can install itself.
    func confirmUpdatingAll() {
        guard let installable = appUpdates?.installable, !installable.isEmpty else { return }
        confirmingUpdates = UpdateBatch(candidates: installable)
    }

    private func forgetApps() {
        apps = nil
        appFiles = [:]
        appChosen = [:]
        selectedApp = nil
    }

    private func loadActivity() {
        guard !leaving else { return }
        Task {
            if let page = await connection.send(.activity)?.activity { activity = page }
        }
    }

    /// Asks the Helper to do something, and says what went wrong if it did.
    @discardableResult
    func send(_ command: HelperCommand) async -> HelperReply? {
        guard !leaving else { return nil }
        guard let reply = await connection.send(command) else {
            problem = Self.unreachable
            return nil
        }
        if let error = reply.error { problem = error }
        if let snapshot = reply.snapshot { take(snapshot) }
        return reply
    }

    func perform(_ command: HelperCommand) {
        Task { await send(command) }
    }

    /// Closes the Helper and opens it again: after an update, or once Full Disk Access is given.
    func restartHelper() {
        Task {
            if let reply = await send(.quit), reply.error == nil {
                try? await Task.sleep(for: .seconds(1))
                connect()
            }
        }
    }

    // MARK: Full Disk Access

    func openFullDiskAccessSettings() {
        UserDefaults.standard.set(true, forKey: Self.awaitingAccess)
        NSWorkspace.shared.open(Self.fullDiskAccessPane)
    }

    func stopAwaitingFullDiskAccess() {
        if UserDefaults.standard.bool(forKey: Self.awaitingAccess) {
            UserDefaults.standard.removeObject(forKey: Self.awaitingAccess)
        }
    }

    /// A Helper that was already running when Full Disk Access was given may not have it until it's opened again, so
    /// coming back from System Settings does that.
    private func restartForAccess() {
        guard UserDefaults.standard.bool(forKey: Self.awaitingAccess), let snapshot, !snapshot.access.fullDiskAccess,
              snapshot.work == nil, Date().timeIntervalSince(accessRestart) > 10 else { return }
        accessRestart = Date()
        restartHelper()
    }

    // MARK: Scanning and cleaning

    /// Where a section is: what its part of the window shows.
    enum Stage: Equatable {
        case waking, landing, working(WorkProgress), problem(String), found([ToolResults]), reviewing([ToolResults]),
             cleaned(CleanReport)
    }

    func stage(_ page: Page) -> Stage {
        let tools = page.tools
        guard let snapshot else { return .waking }
        if let work = snapshot.work, work.tools.contains(where: tools.contains) { return .working(work) }
        if let problem = snapshot.rulesProblem { return .problem(problem) }
        if let report = snapshot.cleaned, report.tools.contains(where: tools.contains) { return .cleaned(report) }
        let found = tools.compactMap { results[$0] }
        guard !found.isEmpty else { return .landing }
        if let reviewing, found.contains(where: { $0.tool == reviewing && !$0.groups.isEmpty }) { return .reviewing(found) }
        return .found(found)
    }

    /// Opens a section of the window, closing any review.
    func go(_ page: Page) {
        reviewing = nil
        self.page = page
    }

    /// Scans with every tool of a section. Deep Clean then looks at Speed and the apps too, unless it was stopped.
    func scan(_ page: Page) {
        go(page)
        Task {
            if page == .applications {
                if let inventory = await send(.scanApps)?.apps { show(inventory) }
            } else {
                let found = await send(.scan(page.tools))?.found ?? []
                for one in found { show(one) }
                guard page == .deepClean, !found.isEmpty, !found.contains(where: \.isPartial) else { return }
                if let report = await send(.lookAtSpeed)?.speed { take(speed: report) }
                if let inventory = await send(.scanApps)?.apps { show(inventory) }
            }
        }
    }

    /// Opens the review at a tool's finds: the first with any, unless one is named.
    func review(_ found: [ToolResults], at tool: Tool? = nil) {
        reviewing = tool ?? found.first { !$0.groups.isEmpty }?.tool
    }

    func stop() { perform(.stop) }

    func isChosen(_ item: ResultItem, in tool: Tool) -> Bool { chosen[tool]?.contains(item.id) == true }

    /// Ticks or unticks an item. One whose app is open can't be ticked until it's closed, and the last copy of
    /// something with copies can't be ticked at all: one copy always stays.
    func toggle(_ item: ResultItem, in tool: Tool) {
        guard item.blockedBy == nil else { return }
        if isChosen(item, in: tool) {
            chosen[tool]?.remove(item.id)
            return
        }
        if Self.keepsACopy(tool), let group = results[tool]?.groups.first(where: { $0.items.contains { $0.id == item.id } }),
           group.items.allSatisfy({ $0.id == item.id || isChosen($0, in: tool) }) {
            NSSound.beep()
            return
        }
        chosen[tool, default: []].insert(item.id)
    }

    /// Ticks or unticks everything in a group that can be. In a group of copies, ticking all leaves the copy to keep.
    func choose(_ group: ResultGroup, in tool: Tool, _ on: Bool) {
        if on, Self.keepsACopy(tool) {
            keep(.smart, in: group, of: tool)
            return
        }
        for item in group.items where item.blockedBy == nil {
            if on { chosen[tool, default: []].insert(item.id) } else { chosen[tool]?.remove(item.id) }
        }
    }

    /// Tools whose groups are copies of one thing, of which one always stays.
    static func keepsACopy(_ tool: Tool) -> Bool { tool == .duplicates || tool == .similarImages }

    /// Which copy to keep when the rest are ticked in one go.
    enum Keeper: String, CaseIterable, Identifiable {
        /// The copy Smart Select picks: listed first.
        case smart = "Smart Select"
        case newest = "Keep the Newest"
        case oldest = "Keep the Oldest"
        var id: Self { self }
    }

    /// The copy in a group that stays: the first one not ticked.
    func keptCopy(in group: ResultGroup, of tool: Tool) -> ResultItem? {
        group.items.first { !isChosen($0, in: tool) }
    }

    /// Ticks every copy in a group but the one to keep.
    func keep(_ keeper: Keeper, in group: ResultGroup, of tool: Tool) {
        let kept: ResultItem? = switch keeper {
        case .smart: group.items.first
        case .newest: group.items.max { ($0.modified ?? .distantPast) < ($1.modified ?? .distantPast) }
        case .oldest: group.items.min { ($0.modified ?? .distantPast) < ($1.modified ?? .distantPast) }
        }
        guard let kept else { return }
        for item in group.items where item.blockedBy == nil {
            if item.id == kept.id { chosen[tool]?.remove(item.id) } else { chosen[tool, default: []].insert(item.id) }
        }
    }

    /// Ticks every copy but one in every group of a tool's finds.
    func keep(_ keeper: Keeper, in tool: Tool) {
        for group in results[tool]?.groups ?? [] { keep(keeper, in: group, of: tool) }
    }

    /// Ticks in a group just what the scan ticked itself.
    func chooseRecommended(_ group: ResultGroup, in tool: Tool) {
        for item in group.items where item.blockedBy == nil {
            if item.selected { chosen[tool, default: []].insert(item.id) } else { chosen[tool]?.remove(item.id) }
        }
    }

    func chosenItems(_ tool: Tool) -> [ResultItem] {
        let ids = chosen[tool] ?? []
        return results[tool]?.groups.flatMap(\.items).filter { ids.contains($0.id) } ?? []
    }

    func chosenItems(_ tools: [Tool]) -> [ResultItem] { tools.flatMap { chosenItems($0) } }

    func chosenBytes(_ tool: Tool) -> Int64 { chosenItems(tool).reduce(0) { $0 + $1.bytes } }

    /// What's ticked across tools frees, counting a file two tools found once.
    func chosenBytes(_ tools: [Tool]) -> Int64 {
        Self.bytesTogether(tools.flatMap { tool in chosenItems(tool).map { (tool, $0) } })
    }

    /// Where an item is, to count each place once and nothing inside a folder that's going too. Privacy's finds are
    /// each their own, though two clear the same database or have no file of their own, so each is its own place.
    static func place(_ item: ResultItem, of tool: Tool) -> String {
        tool == .privacy ? "privacy:" + item.id.replacingOccurrences(of: "/", with: ":") : item.path
    }

    /// Items from several tools, each place once, the first time it comes, and nothing inside a folder also there.
    static func together(_ items: [(Tool, ResultItem)]) -> [(Tool, ResultItem)] {
        ResultItem.outermost(items) { place($0.1, of: $0.0) }
    }

    static func bytesTogether(_ items: [(Tool, ResultItem)]) -> Int64 {
        together(items).reduce(0) { $0 + $1.1.bytes }
    }

    /// What a section's scan found, counting a file two tools found once; from the summaries while the results
    /// themselves aren't here.
    func foundBytes(_ tools: [Tool]) -> Int64 {
        let found = tools.compactMap { results[$0] }
        guard found.count == tools.count else {
            return tools.compactMap { snapshot?.summary($0)?.bytes }.reduce(0, +)
        }
        return Self.bytesTogether(found.flatMap { results in results.groups.flatMap(\.items).map { (results.tool, $0) } })
    }

    /// Ticks or unticks everything in a tool's scan that can be.
    func choose(all tool: Tool, _ on: Bool) {
        for group in results[tool]?.groups ?? [] { choose(group, in: tool, on) }
    }

    /// Asks before cleaning what's ticked in these tools. `sharingSpace` is Duplicates' Keep Both, Free the Space.
    func confirm(_ tools: [Tool], sharingSpace: Bool = false) {
        let tools = tools.filter { !chosenItems($0).isEmpty && (!sharingSpace || $0 == .duplicates) }
        guard !tools.isEmpty else { return }
        confirming = CleanUp(tools: tools, sharesSpace: sharingSpace)
    }

    func clean(_ cleanUp: CleanUp) {
        // Each file once, by the first tool that has it, and nothing inside a folder that's going too.
        let going = Self.together(cleanUp.tools.flatMap { tool in chosenItems(tool).map { (tool, $0) } })
        let choices = cleanUp.tools.map { tool in
            CleanChoice(tool: tool, items: going.filter { $0.0 == tool }.map(\.1.id),
                        sharesSpace: cleanUp.sharesSpace && tool == .duplicates)
        }.filter { !$0.items.isEmpty }
        confirming = nil
        guard !choices.isEmpty else { return }
        reviewing = nil
        Task {
            // Only a clean-up that happened clears the ticks: one the Helper refused, busy say, keeps them as they were,
            // and the scan stays to clean from.
            guard await send(.clean(choices))?.cleaned != nil else { return }
            for choice in choices {
                results[choice.tool] = nil
                chosen[choice.tool] = nil
            }
        }
    }

    /// Closes a section's scan, or the report of its clean-up.
    func dismiss(_ page: Page) {
        reviewing = nil
        if page == .spaceMap || page == .cloudFolders {
            dismissMeasure(page)
            return
        }
        // In Applications, only the report closes: the apps, and what removed ones left behind, stay to choose from.
        let tools = page == .applications ? (snapshot?.cleaned?.tools ?? []).filter(page.tools.contains) : page.tools
        guard !tools.isEmpty else { return }
        for tool in tools {
            results[tool] = nil
            chosen[tool] = nil
        }
        perform(.dismiss(tools))
    }

    /// Never offers this again, in any tool.
    func ignore(_ item: ResultItem, in tool: Tool) {
        var settings = settings
        guard !settings.ignored.contains(item.path) else { return }
        settings.ignored.append(item.path)
        self.settings = settings
        chosen[tool]?.remove(item.id)
        if var found = results[tool] {
            for index in found.groups.indices { found.groups[index].items.removeAll { $0.id == item.id } }
            found.groups.removeAll { $0.items.isEmpty }
            results[tool] = found
        }
    }

    func stopIgnoring(_ path: String) {
        var settings = settings
        settings.ignored.removeAll { $0 == path }
        self.settings = settings
    }

    func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    // MARK: Clutter

    /// Has Clutter look in a folder or drive the person picks.
    func chooseClutterFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Look Here"
        panel.message = "Choose a folder or drive for Clutter to look in."
        if let folder = settings.clutterFolder { panel.directoryURL = URL(fileURLWithPath: folder) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        lookForClutter(in: url.path)
    }

    /// Has Clutter look in `folder`, or the home folder when nil.
    func lookForClutter(in folder: String?) {
        if let folder, Clutter.isLeftOut(folder, home: NSHomeDirectory()) {
            problem = "Clutter looks through your own files, so it never looks in Library, Applications, hidden folders or macOS’s own folders, where apps keep what’s theirs. Tidy Up and Applications look there, knowing what each thing is."
            return
        }
        var settings = settings
        settings.clutterFolder = folder == NSHomeDirectory() ? nil : folder
        self.settings = settings
    }

    /// Groups Large & Old Files' finds another way, keeping what's ticked.
    func group(largeFilesBy grouping: LargeFilesScan.Grouping) {
        guard grouping != largeFilesGrouping else { return }
        largeFilesGrouping = grouping
        Task {
            guard let found = await send(.groupLargeFiles(grouping))?.results else { return }
            let paths = Set(chosenItems(.largeFiles).map(\.path))
            results[.largeFiles] = found
            chosen[.largeFiles] = Set(found.groups.flatMap(\.items).filter { paths.contains($0.path) }.map(\.id))
        }
    }

    /// Groups Similar Images' finds again at another step, from the prints the Helper remembers, keeping what's ticked
    /// where the picture is still in a set; the step is kept for the next scan.
    func match(similarImagesAt level: SimilarityLevel) {
        guard level != settings.similarityLevel else { return }
        Task {
            guard let reply = await send(.matchSimilarImages(level)) else { return }
            guard let found = reply.results else { return }
            let paths = Set(chosenItems(.similarImages).map(\.path))
            results[.similarImages] = found
            // A set where every picture would be ticked keeps its first, the one best to keep.
            var ticked = Set<String>()
            for group in found.groups {
                let picked = group.items.filter { paths.contains($0.path) }
                ticked.formUnion((picked.count == group.items.count ? Array(picked.dropFirst()) : picked).map(\.id))
            }
            chosen[.similarImages] = ticked
        }
    }

    // MARK: Applications

    /// What an app keeps around the Mac, once it's been read.
    func files(of app: InstalledApp) -> ToolResults? { appFiles[app.path] }

    /// Reads what an app keeps around the Mac, as it's opened.
    func loadFiles(of app: InstalledApp) {
        guard appFiles[app.path] == nil, !loadingFiles.contains(app.path), !leaving else { return }
        loadingFiles.insert(app.path)
        Task {
            if let found = await send(.appFiles(app.path))?.results {
                appFiles[app.path] = found
                appChosen[app.path] = Set(found.groups.flatMap(\.items).filter(\.selected).map(\.id))
            }
            loadingFiles.remove(app.path)
        }
    }

    func isChosen(_ item: ResultItem, of app: InstalledApp) -> Bool { appChosen[app.path]?.contains(item.id) == true }

    func toggle(_ item: ResultItem, of app: InstalledApp) {
        if isChosen(item, of: app) { appChosen[app.path]?.remove(item.id) } else { appChosen[app.path, default: []].insert(item.id) }
    }

    func choose(_ group: ResultGroup, of app: InstalledApp, _ on: Bool) {
        for item in group.items {
            if on { appChosen[app.path, default: []].insert(item.id) } else { appChosen[app.path]?.remove(item.id) }
        }
    }

    /// What's ticked of an app's files, without the app itself.
    func chosenFiles(of app: InstalledApp) -> [ResultItem] {
        let ids = appChosen[app.path] ?? []
        return appFiles[app.path]?.groups.filter { $0.id != AppFileKind.app.rawValue }.flatMap(\.items)
            .filter { ids.contains($0.id) } ?? []
    }

    /// Asks before uninstalling an app, or resetting it.
    func confirmRemoving(_ app: InstalledApp, keepApp: Bool) {
        guard app.refusal == nil, !(keepApp && chosenFiles(of: app).isEmpty) else { return }
        removingApp = AppRemovalChoice(app: app, keepApp: keepApp)
    }

    func remove(_ choice: AppRemovalChoice) {
        removingApp = nil
        let app = choice.app
        let items = chosenFiles(of: app).map(\.id) + (choice.keepApp ? [] : [app.path])
        Task {
            if let reply = await send(.uninstall(AppChoice(app: app.path, items: items, keepApp: choice.keepApp))),
               let inventory = reply.apps {
                appFiles[app.path] = nil
                appChosen[app.path] = nil
                show(inventory)
            }
        }
    }

    // MARK: Activity

    func putBack(_ entries: [TrashedEntry]) {
        perform(.putBack(ids: entries.map(\.id)))
    }

    // MARK: Opening

    /// The pages the menu-bar paw asks for.
    func open(_ urls: [URL]) {
        guard hasOpened else {
            linksWhileOpening += urls
            return
        }
        for url in urls where url.scheme == HelperNames.urlScheme {
            switch url.host() {
            case "deepclean": go(.deepClean)
            case "tidyup": go(.tidyUp)
            case "speed": go(.speed)
            case "applications": go(.applications)
            case "leftovers":
                go(.applications)
                reviewing = .leftovers
            case "updates":
                go(.applications)
                openUpdater()
            case "clutter": go(.clutter)
            case "spacemap": go(.spaceMap)
            case "cloud": go(.cloudFolders)
            case "privacy": go(.privacy)
            case "tools": go(.tools)
            case "activity": go(.activity)
            case "settings":
                // tidypaws://settings/menubar opens at that tab.
                let tab = url.pathComponents.dropFirst().first.flatMap { name in
                    SettingsTab.allCases.first { $0.rawValue.lowercased() == name.lowercased() }
                }
                showSettings(tab ?? .general)
            case "update": updater.install()
            default: break
            }
        }
    }

    /// For Help ▸ Uninstall TidyPaws…: stops talking to the Helper, which is about to be taken out of macOS, so the window
    /// doesn't open or register it again.
    func letHelperGo() {
        leaving = true
        connecting?.cancel()
        connecting = nil
    }

    func showSettings(_ tab: SettingsTab) {
        settingsTab = tab
        wantsSettings = true
    }

    #if DEBUG
    /// For `-TPSnapshots`: shows made-up records without asking the Helper for anything.
    func show(sample: HelperSnapshot, results found: [ToolResults] = [], activity page: ActivityPage = ActivityPage(),
              helper state: HelperRegistration.State = .enabled, apps inventory: AppInventory? = nil,
              files: [String: ToolResults] = [:]) {
        snapshot = sample
        for results in found { show(results) }
        forgetApps()
        if let inventory { show(inventory) }
        for (path, found) in files {
            appFiles[path] = found
            appChosen[path] = Set(found.groups.flatMap(\.items).filter(\.selected).map(\.id))
        }
        activity = page
        helper = state
    }

    /// For `-TPSnapshots`: shows made-up finds for one of the tools, with what's ticked.
    func show(sample found: ToolResults, chosen ids: Set<String>) {
        results[found.tool] = found
        chosen[found.tool] = ids
    }

    /// For `-TPSnapshots`: shows a made-up check for updates, and how some went.
    func show(updates: AppUpdates?, outcomes: [UpdateOutcome] = []) {
        appUpdates = updates
        updateOutcomes = Dictionary(outcomes.map { ($0.appPath, $0) }, uniquingKeysWith: { $1 })
    }
    #endif
}
