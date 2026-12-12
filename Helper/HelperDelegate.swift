import AppKit
import os
import TidyPawsKit

@MainActor
final class HelperDelegate: NSObject, NSApplicationDelegate {
    private var core: HelperCore!
    private var server: HelperServer!
    private var menuBar: MenuBar!
    private var monitor: MonitorModel!
    /// Activity's revision when the last clean-up's date was read, so it's read again only after another.
    private var cleanupRevision: Int?
    private var lastCleanup: Date?
    private var updates: HelperUpdates!
    private var leaving: Task<Void, Never>?
    private var scheduling: Task<Void, Never>?
    private let notices = Notices()
    private var appWatcher: AppWatcher?
    private var noticing: Task<Void, Never>?
    /// The schedule last seen, to notice when the person changes it.
    private var schedule: ScanSchedule?
    /// When the last scheduled scan was, or when the schedule was last set: its next time comes after that.
    private static let lookedKey = "scheduleLooked"
    /// When the Screen Cleaning reminder was last sent, or turned on.
    private static let remindedKey = "screenCleaningReminded"
    /// Whether the Screen Cleaning reminder was on, when last seen.
    private var reminding: Bool?
    private let log = Logger(subsystem: TidyIdentifiers.helper, category: "Helper")

    /// TidyPaws' app, which the Helper is inside.
    static var app: URL {
        (0 ..< 4).reduce(Bundle.main.bundleURL) { url, _ in url.deletingLastPathComponent() }
    }

    /// Opens the app at one of its pages.
    static func open(_ page: String) {
        guard let url = URL(string: "\(HelperNames.urlScheme)://\(page)") else { return }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }

    func applicationDidFinishLaunching(_: Notification) {
        #if DEBUG
        if HelperSelfTest.run() { return }
        if PanelSnapshots.run() { return }
        #endif
        do {
            core = try HelperCore(folder: TidyIdentifiers.supportFolder())
        } catch {
            log.fault("TidyPaws couldn’t open its records: \(error.localizedDescription, privacy: .public)")
            // Leaving as though all were well: launchd would only open it into the same trouble again.
            exit(0)
        }
        server = HelperServer(core: core)
        monitor = MonitorModel(folder: core.supportFolder)
        monitor.tell = { [weak self] alert in self?.notices.tell(alert) }
        monitor.withdraw = { [weak self] ids in self?.notices.withdraw(ids) }
        notices.onSnooze = { [weak self] id, length in self?.monitor.snooze(id, for: length) }
        notices.onShowPanel = { [weak self] in self?.menuBar.showPanel() }
        monitor.onVerdict = { [weak self] verdict in self?.core.health = verdict }
        menuBar = MenuBar(core: core, monitor: monitor)
        updates = HelperUpdates()
        updates.onChange = { [weak self] in self?.core.updateAvailable = self?.updates.available }
        updates.onInstall = { Self.open("update") }
        core.checkForAppUpdates = { [weak self] in self?.updates.checkNow() }
        menuBar.onCheckForUpdates = { [weak self] in self?.updates.checkNow() }
        core.onChange = { [weak self] in self?.changed() }
        server.onClientsChanged = { [weak self] in self?.changed() }
        server.start()
        core.start()
        updates.start()
        monitor.start()
        startSchedule()
        watchApps()
        if !core.settings.startAtLogin { leaveIfNobodyNeedsIt(after: 5) }
        changed()
    }

    private func changed() {
        server.push()
        monitor.apply(core.settings)
        monitor.update(facts: facts())
        scheduleChanged()
        reminderChanged()
        if core.settings.watchesApps != (appWatcher != nil) { watchApps() }
        // With "Open at login" off, the broom shows only while TidyPaws is being used.
        let inUse = core.settings.startAtLogin || isNeeded
        menuBar.refresh(visible: core.settings.showsMenuBarIcon && inUse)
        if core.settings.startAtLogin || isNeeded {
            leaving?.cancel()
            leaving = nil
        } else if leaving == nil {
            leaveIfNobodyNeedsIt(after: 30)
        }
    }

    // MARK: The menu bar's monitor

    /// What the Helper knows that bears on the Mac's health, for the panel.
    private func facts() -> HelperFacts {
        if cleanupRevision != core.revision {
            cleanupRevision = core.revision
            // The newest of Cleanup's clean-ups in Activity: Cleanup's scan is gone once it has cleaned.
            let entries = (try? core.ledger.page(limit: 20).entries) ?? []
            lastCleanup = entries.filter { Tool.cleanup.contains($0.tool) }.compactMap { $0.finished ?? $0.started }.max()
        }
        let snapshot = core.snapshot
        return HelperFacts(summaries: snapshot.summaries, appUpdateCount: snapshot.appUpdateCount,
                           unusedApps: core.apps?.apps.filter { $0.isUnused() }.count ?? 0,
                           fullDiskAccess: snapshot.access.fullDiskAccess, lastScan: lastCleanup,
                           updateAvailable: snapshot.updateAvailable, work: snapshot.work)
    }

    // MARK: Scheduled scans

    /// Checks each minute whether a scheduled scan is due, though never in the Helper's first two minutes, so it stays
    /// out of the way at login. It only looks, and says what it found: cleaning is always the person's choice.
    private func startSchedule() {
        scheduling = Task { [weak self] in
            try? await Task.sleep(for: .seconds(120))
            while !Task.isCancelled {
                await self?.scanIfDue()
                self?.remindIfDue()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    /// Not while the window is open, or anything else is under way: the person is busy with TidyPaws already.
    private func scanIfDue() async {
        let looked = UserDefaults.standard.object(forKey: Self.lookedKey) as? Date ?? Date()
        guard core.settings.schedule.isDue(since: looked, now: Date()), !isNeeded else { return }
        UserDefaults.standard.set(Date(), forKey: Self.lookedKey)
        log.info("Scanning on schedule")
        guard let found = await core.scanOnSchedule() else { return }
        notices.tell(found: found)
    }

    /// A schedule just set, or changed, starts counting from now, rather than looking at once.
    private func scheduleChanged() {
        let now = core.settings.schedule
        guard now != schedule else { return }
        let first = schedule == nil
        schedule = now
        if !first || UserDefaults.standard.object(forKey: Self.lookedKey) == nil {
            UserDefaults.standard.set(Date(), forKey: Self.lookedKey)
        }
        if now.isOn { notices.askPermission() }
    }

    // MARK: The Screen Cleaning reminder

    /// Reminds the person to clean the screen, when they asked to be and two weeks have gone by, but not while they're
    /// using TidyPaws. Clicking it asks before Screen Cleaning starts, as Tools does.
    private func remindIfDue() {
        let settings = core.settings
        guard settings.remindsToCleanScreen, !isNeeded else { return }
        let reminded = UserDefaults.standard.object(forKey: Self.remindedKey) as? Date
        guard ScreenCleaningReminder.isDue(since: [reminded, settings.screenCleanedAt], now: Date()) else { return }
        UserDefaults.standard.set(Date(), forKey: Self.remindedKey)
        log.info("Reminding about Screen Cleaning")
        notices.remindToCleanScreen()
    }

    /// A reminder just turned on counts its two weeks from now.
    private func reminderChanged() {
        let on = core.settings.remindsToCleanScreen
        guard on != reminding else { return }
        let first = reminding == nil
        reminding = on
        guard on else { return }
        if !first || UserDefaults.standard.object(forKey: Self.remindedKey) == nil {
            UserDefaults.standard.set(Date(), forKey: Self.remindedKey)
        }
        notices.askPermission()
    }

    // MARK: Apps that are removed

    /// Watches the folders apps are in, when the person wants to hear about apps that are removed: dragged to the Trash,
    /// deleted, or removed by Homebrew or Launchpad. It only says what each left behind.
    private func watchApps() {
        appWatcher?.stop()
        appWatcher = nil
        noticing?.cancel()
        guard core.settings.watchesApps else { return }
        let places = AppFinder(environment: core.environment).places.map(\.folder)
        let watcher = AppWatcher(paths: places) { [weak self] in self?.appsChanged() }
        appWatcher = watcher
        watcher.start()
        // What to compare with: the apps there are now.
        Task { [weak self] in await self?.core.readAppsIfNeeded() }
    }

    /// Waits for things to settle, as an app is often moved in steps, and for other work to finish.
    private func appsChanged() {
        noticing?.cancel()
        noticing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            while !Task.isCancelled {
                guard let self else { return }
                if let gone = await core.noticeAppChanges() {
                    if !gone.isEmpty { log.info("\(gone.count) apps went") }
                    notices.tell(gone: gone)
                    return
                }
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    /// The window is open, the command is asking, or a scan or clean-up is on.
    private var isNeeded: Bool { server.clientCount > 0 || core.isWorking }

    /// Quits when "Open at login" is off and nothing is going on. launchd opens it again when the window or the command
    /// connects.
    private func leaveIfNobodyNeedsIt(after seconds: Double) {
        leaving?.cancel()
        leaving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self, !core.settings.startAtLogin, !isNeeded else { return }
            NSApp.terminate(nil)
        }
    }
}
