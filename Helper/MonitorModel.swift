import AppKit
import os
import TidyPawsKit

/// What the Helper knows that bears on the Mac's health, gathered from `HelperCore` whenever it changes.
nonisolated struct HelperFacts: Sendable, Equatable {
    /// Each tool's last scan, until it's cleaned or closed.
    var summaries: [ToolSummary] = []
    /// How many app updates the last check found; nil when apps haven't been checked.
    var appUpdateCount: Int?
    /// Apps not opened for six months, when Applications has looked at the apps.
    var unusedApps = 0
    var fullDiskAccess = true
    /// When Tidy Up last scanned, or last cleaned up: whichever was later.
    var lastScan: Date?
    var updateAvailable: String?
    /// The scan or clean-up under way.
    var work: WorkProgress?

    /// What Tidy Up's last scan found to clean, as it ticks it to begin with: the Trash is counted on its own.
    var junkBytes: Int64 {
        summaries.filter { Tool.tidyUp.contains($0.tool) && $0.tool != .trashBins }.reduce(0) { $0 + $1.selectedBytes }
    }
}

/// The menu bar's monitor: it reads the Mac every 2 seconds while the panel is open, and once a minute otherwise, for the
/// alerts. It only ever looks. Nothing is removed, emptied or changed because of what it reads: the panel's buttons open
/// TidyPaws, quit an app politely, or eject a drive, and only when the person clicks them.
@Observable
@MainActor
final class MonitorModel {
    private(set) var reading = MonitorReading()
    private(set) var verdict = HealthVerdict(health: .good, reasons: [])
    private(set) var settings = TidySettings()
    private(set) var facts = HelperFacts()
    /// Drives being ejected, by path, and why one couldn't be.
    private(set) var ejecting: Set<String> = []
    private(set) var problem: String?
    let speedTest = SpeedTest()
    /// The last few minutes of readings while the panel is open, for its charts.
    private(set) var history = MonitorHistory()
    /// The tile whose details show beside the panel, if one does.
    var detail: PanelSection? {
        didSet { if detail != oldValue { onDetail(detail) } }
    }
    /// How tall the panel's sections may grow before they scroll.
    var scrollHeight: CGFloat = 560

    /// What the panel's buttons do beyond it: set by the menu bar.
    @ObservationIgnored var onOpen: (String) -> Void = { _ in }
    @ObservationIgnored var onCheckForUpdates: () -> Void = {}
    @ObservationIgnored var onAbout: () -> Void = {}
    /// Shows or hides the details beside the panel: set by the menu bar.
    @ObservationIgnored var onDetail: (PanelSection?) -> Void = { _ in }
    /// Sends an alert as a notification, and takes back those that no longer stand: set by the Helper.
    @ObservationIgnored var tell: (MonitorAlert) -> Void = { _ in }
    @ObservationIgnored var withdraw: (Set<String>) -> Void = { _ in }
    /// Told the verdict each time it's worked out, so the window's Deep Clean can say the same.
    @ObservationIgnored var onVerdict: (HealthVerdict) -> Void = { _ in }

    @ObservationIgnored private let sampler = MonitorSampler()
    @ObservationIgnored private var pressure = PressureHistory()
    @ObservationIgnored private var record: AlertRecord
    @ObservationIgnored private let recordFile: URL?
    /// The alerts that stood at the last check, so those that stop standing can be taken back.
    @ObservationIgnored private var standing: Set<String> = []
    @ObservationIgnored private var watching: Task<Void, Never>?
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private let log = Logger(subsystem: TidyIdentifiers.helper, category: "Monitor")

    /// How often the panel's figures are read while it's open, and the alerts' otherwise.
    static let panelInterval: Duration = .seconds(2)
    static let alertInterval: TimeInterval = 60
    /// The same alert is sent at most once a day, however often it comes and goes.
    static let tellAgainAfter: TimeInterval = 24 * 60 * 60
    /// When Tidy Up last scanned, kept between launches, since a scan's results last only until the Helper quits.
    private static let lastScanKey = "monitorLastScan"

    /// `folder`: where the alerts' record is kept; nil keeps it only in memory.
    init(folder: URL?) {
        recordFile = folder?.appendingPathComponent("Alerts.json")
        record = recordFile.flatMap(AlertRecord.load) ?? AlertRecord()
    }

    var isPanelOpen: Bool { refreshing != nil }

    // MARK: Reading

    /// Starts the alerts' reading, once a minute.
    func start() {
        watching?.cancel()
        watching = Task { [weak self] in
            try? await Task.sleep(for: .seconds(10))
            while !Task.isCancelled {
                await self?.checkOnSchedule()
                try? await Task.sleep(for: .seconds(Self.alertInterval))
            }
        }
    }

    /// Reads everything at once, then every 2 seconds while the panel is open. The first rates come half a second in.
    func panelOpened() {
        guard refreshing == nil else { return }
        history = MonitorHistory()
        refreshing = Task { [weak self, sampler] in
            await sampler.restartRates()
            await self?.read(.panel)
            try? await Task.sleep(for: .milliseconds(500))
            while !Task.isCancelled {
                await self?.read(.panel)
                try? await Task.sleep(for: Self.panelInterval)
            }
        }
    }

    func panelClosed() {
        refreshing?.cancel()
        refreshing = nil
        problem = nil
        detail = nil
    }

    /// Shows a tile's details beside the panel, or hides them when they're already showing.
    func toggleDetail(_ section: PanelSection) {
        detail = detail == section ? nil : section
    }

    private func read(_ scope: MonitorSampler.Scope) async {
        let new = await sampler.read(scope)
        guard !Task.isCancelled || scope == .alerts else { return }
        show(new)
    }

    /// Takes a reading in: the panel keeps what this scope didn't read from the last full one.
    private func show(_ new: MonitorReading) {
        if let memory = new.memory { pressure.record(memory.pressure, at: new.readAt) }
        if new.cpu == nil {
            var kept = reading
            kept.storage = new.storage
            kept.trashBytes = new.trashBytes
            kept.memory = new.memory
            kept.devices = new.devices
            kept.readAt = new.readAt
            reading = kept
        } else {
            reading = new
            history.record(new)
        }
        judge()
    }

    /// Once a minute: a reading of its own while the panel is closed, the panel's latest while it's open.
    private func checkOnSchedule() async {
        if !isPanelOpen { await read(.alerts) }
        checkAlerts(now: Date())
    }

    // MARK: Health

    /// What the Helper knows now. Tidy Up's last scan is remembered, so health can say how long ago it was.
    func update(facts new: HelperFacts) {
        var new = new
        let scanned = new.summaries.filter { Tool.tidyUp.contains($0.tool) }.map(\.scannedAt).max()
        let remembered = UserDefaults.standard.object(forKey: Self.lastScanKey) as? Date
        if let scanned, remembered.map({ scanned > $0 }) ?? true {
            UserDefaults.standard.set(scanned, forKey: Self.lastScanKey)
        }
        new.lastScan = [new.lastScan, scanned, remembered].compactMap { $0 }.max()
        guard new != facts else { return }
        facts = new
        judge()
    }

    private func judge() {
        let now = verdict(at: Date())
        if now != verdict { verdict = now }
        // Only once something has been read: until then the verdict rests on nothing.
        if reading.storage != nil { onVerdict(now) }
    }

    func verdict(at now: Date) -> HealthVerdict {
        HealthVerdict.judge(Self.healthInputs(reading: reading, facts: facts), thresholds: thresholds, now: now)
    }

    /// The health verdict's thresholds, with the alerts' own for space and the Trash, so the two agree.
    var thresholds: HealthThresholds {
        HealthThresholds(lowSpaceFraction: settings.alerts.lowSpaceFraction, trashBytes: settings.alerts.trashLimit)
    }

    /// What the verdict is made from. What wasn't read is left out rather than guessed: the Trash's size, when TidyPaws
    /// can't look in it, comes from Trash Bins' last scan if there was one.
    nonisolated static func healthInputs(reading: MonitorReading, facts: HelperFacts) -> HealthInputs {
        let trash = reading.trashBytes ?? facts.summaries.first { $0.tool == .trashBins }?.bytes ?? 0
        return HealthInputs(freeSpaceFraction: reading.storage?.startup.map(\.freeFraction), junkBytes: facts.junkBytes,
                            trashBytes: trash, pendingUpdates: facts.appUpdateCount ?? 0, unusedApps: facts.unusedApps,
                            uptime: reading.cpu?.uptime, batteryCondition: reading.battery?.condition,
                            hasFullDiskAccess: facts.fullDiskAccess, lastScan: facts.lastScan)
    }

    // MARK: Settings

    /// New settings: an alert turned back on starts afresh, its snoozes forgotten; one turned off takes back what it
    /// said.
    func apply(_ new: TidySettings) {
        let old = settings
        guard new != old else { return }
        settings = new
        let turnedOn = old.alertsOff.subtracting(new.alertsOff)
        let turnedOff = new.alertsOff.subtracting(old.alertsOff)
        if !turnedOn.isEmpty {
            record.wake(kinds: turnedOn)
            save()
        }
        let quiet = standing.filter { id in turnedOff.contains { AlertRecord.id(id, isOf: $0) } }
        if !quiet.isEmpty {
            withdraw(quiet)
            standing.subtract(quiet)
        }
        judge()
    }

    // MARK: Alerts

    /// Sends each alert that stands and hasn't been snoozed or sent in the last day, and takes back those that no
    /// longer stand. It only says so: nothing is ever removed because of an alert.
    func checkAlerts(now: Date) {
        record.snoozes.removeExpired(now: now)
        let current = MonitorAlerts.current(storage: reading.storage, trashBytes: reading.trashBytes, pressure: pressure,
                                            devices: reading.devices, settings: settings.alerts,
                                            snoozes: record.snoozes, now: now)
            .filter { settings.alertIsOn($0.kind) }
        let ids = Set(current.map(\.id))
        let ended = standing.subtracting(ids)
        if !ended.isEmpty { withdraw(ended) }
        standing = ids
        var told = false
        for alert in current where record.mayTell(alert.id, now: now, after: Self.tellAgainAfter) {
            log.info("Alert: \(alert.kind.rawValue, privacy: .public)")
            tell(alert)
            record.told[alert.id] = now
            told = true
        }
        if record.forget(toldBefore: now.addingTimeInterval(-Self.tellAgainAfter)) || told { save() }
    }

    /// From a notification's Snooze choices: that alert, for that drive or device, is put off.
    func snooze(_ id: String, for length: SnoozeLength) {
        record.snoozes.snooze(id, for: length)
        withdraw([id])
        standing.remove(id)
        save()
    }

    private func save() {
        guard let recordFile else { return }
        do {
            try record.save(to: recordFile)
        } catch {
            log.error("The alerts’ record couldn’t be saved: \(error.localizedDescription, privacy: .public)")
        }
    }

    // MARK: The panel's buttons

    /// The regular app, running now, that a consumer is part of: the only kind the panel offers to quit. Finder and
    /// TidyPaws Helper itself aren't offered.
    func runningApp(_ consumer: MonitorReading.Consumer) -> NSRunningApplication? {
        guard let app = consumer.app else { return nil }
        // By its process, as an app macOS keeps elsewhere, such as Safari, runs from another path than its own.
        let pids = Set(consumer.pids)
        return NSWorkspace.shared.runningApplications.first { running in
            running.activationPolicy == .regular && !running.isTerminated
                && (pids.contains(running.processIdentifier) || running.bundleURL?.path == app)
                && running.bundleIdentifier != "com.apple.finder" && running.processIdentifier != getpid()
        }
    }

    /// Asks the app to quit, as its Quit menu item would: it can ask to save first, or say no. Never forced.
    func quit(_ consumer: MonitorReading.Consumer) {
        guard let app = runningApp(consumer) else { return }
        if !app.terminate() {
            problem = "\(consumer.name) didn’t quit. It may be waiting for you to save something."
        }
    }

    /// Ejects a drive, as Finder's Eject does: every volume on the disk is unmounted first. Nothing on it changes.
    func eject(_ volume: StorageSnapshot.Volume) {
        guard !ejecting.contains(volume.path) else { return }
        ejecting.insert(volume.path)
        problem = nil
        let name = volume.name
        FileManager.default.unmountVolume(at: URL(fileURLWithPath: volume.path), options: [.allPartitionsAndEjectDisk]) {
            [weak self] error in
            let reason = error.map { _ in "“\(name)” couldn’t be ejected. Quit the apps using it, then try again." }
            Task { @MainActor in
                guard let self else { return }
                self.ejecting.remove(volume.path)
                if let reason { self.problem = reason }
                if self.isPanelOpen { await self.read(.panel) }
            }
        }
    }

    func clearProblem() { problem = nil }

    #if DEBUG
    /// For the panel's snapshots: made-up readings, shown as they are.
    func show(sample: MonitorReading, facts sampleFacts: HelperFacts, settings sampleSettings: TidySettings = TidySettings(),
              history sampleHistory: MonitorHistory = MonitorHistory(), problem sampleProblem: String? = nil) {
        settings = sampleSettings
        reading = sample
        history = sampleHistory
        facts = sampleFacts
        problem = sampleProblem
        verdict = verdict(at: sample.readAt)
    }
    #endif
}

/// The panel's last few minutes of readings, one every 2 seconds while it's open, oldest first: what its charts draw.
/// Kept only while the panel is open, in memory.
nonisolated struct MonitorHistory: Sendable, Equatable {
    /// Two minutes of readings.
    static let length = 60

    /// The processor's share busy with apps, and with macOS, from 0 to 1.
    var apps: [Double] = []
    var system: [Double] = []
    /// Bytes a second.
    var received: [Double] = []
    var sent: [Double] = []
    var read: [Double] = []
    var written: [Double] = []

    /// Adds what this reading knows. A rate is known only from a second reading on, so its line starts then.
    mutating func record(_ reading: MonitorReading) {
        if let cpu = reading.cpu, cpu.usage != nil {
            Self.add(cpu.user ?? 0, to: &apps)
            Self.add(cpu.system ?? 0, to: &system)
        }
        if let rate = reading.network?.receiveRate { Self.add(rate, to: &received) }
        if let rate = reading.network?.sendRate { Self.add(rate, to: &sent) }
        if let rate = reading.disk?.readRate { Self.add(rate, to: &read) }
        if let rate = reading.disk?.writeRate { Self.add(rate, to: &written) }
    }

    private static func add(_ value: Double, to values: inout [Double]) {
        guard value.isFinite else { return }
        values.append(max(value, 0))
        if values.count > length { values.removeFirst(values.count - length) }
    }
}

/// The alerts sent and snoozed, kept between launches in the Helper's folder, readable only by the person.
nonisolated struct AlertRecord: Codable, Sendable, Equatable {
    var snoozes = AlertSnoozes()
    /// When each alert was last sent, by its ID.
    var told: [String: Date] = [:]

    /// Whether an alert is for this kind: its ID is the kind, then the drive or device it's about.
    static func id(_ id: String, isOf kind: MonitorAlert.Kind) -> Bool {
        id == kind.rawValue || id.hasPrefix(kind.rawValue + ":")
    }

    func mayTell(_ id: String, now: Date, after: TimeInterval) -> Bool {
        told[id].map { now.timeIntervalSince($0) >= after || now < $0 } ?? true
    }

    /// Forgets sending what was sent before `date`; true when anything was forgotten.
    mutating func forget(toldBefore date: Date) -> Bool {
        let kept = told.filter { $0.value >= date }
        guard kept.count != told.count else { return false }
        told = kept
        return true
    }

    /// Shows every alert of these kinds again, whatever drive or device it's about.
    mutating func wake(kinds: Set<MonitorAlert.Kind>) {
        for id in snoozes.snoozed.keys where kinds.contains(where: { Self.id(id, isOf: $0) }) { snoozes.wake(id) }
        told = told.filter { id, _ in !kinds.contains { Self.id(id, isOf: $0) } }
    }

    static func load(from file: URL) -> AlertRecord? {
        guard let data = try? Data(contentsOf: file) else { return nil }
        return try? JSONDecoder().decode(AlertRecord.self, from: data)
    }

    func save(to file: URL) throws {
        let data = try JSONEncoder().encode(self)
        try data.write(to: file, options: .atomic)
        chmod(file.path, 0o600)
    }
}
