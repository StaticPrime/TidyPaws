import Foundation
import Testing
@testable import TidyPawsKit

@Suite("The menu bar's alerts")
struct MonitorAlertTests {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let minute: TimeInterval = 60

    private func volume(_ name: String, total: Int64 = 1_000, usable: Int64, startup: Bool = false,
                        external: Bool = false, readOnly: Bool = false) -> StorageSnapshot.Volume {
        StorageSnapshot.Volume(name: name, path: startup ? "/" : "/Volumes/\(name)", total: total, available: usable,
                               isStartup: startup, isExternal: external, isReadOnly: readOnly)
    }

    @Test("Low space is under 10% usable on the startup disk")
    func lowSpace() {
        #expect(MonitorAlerts.lowSpace(volume("Macintosh HD", usable: 99, startup: true))?.kind == .lowSpace)
        #expect(MonitorAlerts.lowSpace(volume("Macintosh HD", usable: 100, startup: true)) == nil)
        #expect(MonitorAlerts.lowSpace(nil) == nil)
        // What macOS can purge counts as room.
        let purgeable = StorageSnapshot.Volume(name: "Macintosh HD", path: "/", total: 1_000, available: 50,
                                               purgeable: 60, isStartup: true)
        #expect(MonitorAlerts.lowSpace(purgeable) == nil)
    }

    @Test("The Trash is over its limit only past 2 GB, or the limit given")
    func trash() {
        #expect(MonitorAlerts.trashOverLimit(2_000_000_001)?.kind == .trashOverLimit)
        #expect(MonitorAlerts.trashOverLimit(2_000_000_000) == nil)
        #expect(MonitorAlerts.trashOverLimit(600_000_000, limit: 500_000_000) != nil)
    }

    @Test("Memory pressure is mentioned once it has lasted, and not across a gap or once it eases")
    func pressure() {
        var history = PressureHistory()
        history.record(.normal, at: now)
        for minutes in 1...5 { history.record(.warning, at: now + Double(minutes) * minute) }
        // Raised since minute 1: four minutes by minute 5, five by minute 6.
        #expect(MonitorAlerts.memoryPressure(history, minutes: 5, now: now + 5 * minute) == nil)
        history.record(.critical, at: now + 6 * minute)
        #expect(MonitorAlerts.memoryPressure(history, minutes: 5, now: now + 6 * minute)?.kind == .memoryPressure)
        #expect(MonitorAlerts.memoryPressure(history, minutes: 10, now: now + 6 * minute) == nil)
        // A reading too old to go by says nothing.
        #expect(history.duration(at: now + 20 * minute) == nil)

        var eased = history
        eased.record(.normal, at: now + 7 * minute)
        #expect(eased.raisedSince == nil && MonitorAlerts.memoryPressure(eased, now: now + 7 * minute) == nil)

        // Asleep in between: the count starts again.
        var slept = history
        slept.record(.warning, at: now + 30 * minute)
        #expect(slept.raisedSince == now + 30 * minute)
        #expect(MonitorAlerts.memoryPressure(slept, minutes: 5, now: now + 31 * minute) == nil)
    }

    @Test("A device battery is low under 20%, each device on its own")
    func devices() {
        let alerts = MonitorAlerts.deviceBatteriesLow([DeviceBattery(name: "Magic Mouse", percent: 19, address: "aa"),
                                                       DeviceBattery(name: "Magic Mouse", percent: 5, address: "bb"),
                                                       DeviceBattery(name: "Magic Keyboard", percent: 20)])
        #expect(alerts.map(\.id) == ["deviceBatteryLow:aa", "deviceBatteryLow:bb"])
        #expect(alerts[0].title == "Magic Mouse battery is low")
    }

    @Test("An external drive is almost full under 10% usable, but not one that can't be written to")
    func externalDrives() {
        let alerts = MonitorAlerts.externalDrivesAlmostFull([
            volume("Backup", usable: 50, external: true),
            volume("Photos", usable: 100, external: true),
            volume("Installer", usable: 0, external: true, readOnly: true),
            volume("Macintosh HD", usable: 10, startup: true),
        ])
        #expect(alerts.map(\.id) == ["externalDriveAlmostFull:/Volumes/Backup"])
    }

    @Test("Snoozing puts an alert off for a day, 3 days, a week or for good, and survives being saved")
    func snoozes() throws {
        var snoozes = AlertSnoozes()
        snoozes.snooze("trashOverLimit", for: .day, now: now)
        snoozes.snooze("lowSpace", for: .threeDays, now: now)
        snoozes.snooze("memoryPressure", for: .week, now: now)
        snoozes.snooze("deviceBatteryLow:aa", for: .forever, now: now)
        let day: TimeInterval = 24 * 60 * 60
        #expect(snoozes.isSnoozed("trashOverLimit", now: now + day - 1))
        #expect(!snoozes.isSnoozed("trashOverLimit", now: now + day))
        #expect(snoozes.isSnoozed("lowSpace", now: now + 3 * day - 1) && !snoozes.isSnoozed("lowSpace", now: now + 3 * day))
        #expect(snoozes.isSnoozed("memoryPressure", now: now + 7 * day - 1))
        #expect(!snoozes.isSnoozed("memoryPressure", now: now + 7 * day))
        #expect(snoozes.isSnoozed("deviceBatteryLow:aa", now: now + 10_000 * day))
        #expect(!snoozes.isSnoozed("deviceBatteryLow:bb", now: now))

        let saved = try JSONDecoder().decode(AlertSnoozes.self, from: JSONEncoder().encode(snoozes))
        #expect(saved == snoozes)

        snoozes.removeExpired(now: now + 4 * day)
        #expect(Set(snoozes.snoozed.keys) == ["memoryPressure", "deviceBatteryLow:aa"])
        snoozes.wake("deviceBatteryLow:aa")
        #expect(!snoozes.isSnoozed("deviceBatteryLow:aa", now: now))
    }

    @Test("Every alert that applies is given, but for those snoozed")
    func current() {
        var pressure = PressureHistory()
        for minutes in 0...6 { pressure.record(.warning, at: now + Double(minutes) * minute) }
        let storage = StorageSnapshot(volumes: [volume("Macintosh HD", usable: 50, startup: true),
                                                volume("Backup", usable: 20, external: true)], readAt: now)
        let devices = [DeviceBattery(name: "Magic Trackpad", percent: 10)]
        let all = MonitorAlerts.current(storage: storage, trashBytes: 3_000_000_000, pressure: pressure,
                                        devices: devices, now: now + 6 * minute)
        #expect(all.map(\.kind) == [.lowSpace, .trashOverLimit, .memoryPressure, .deviceBatteryLow,
                                    .externalDriveAlmostFull])
        var snoozes = AlertSnoozes()
        snoozes.snooze("trashOverLimit", for: .week, now: now)
        snoozes.snooze("deviceBatteryLow:Magic Trackpad", for: .day, now: now)
        let left = MonitorAlerts.current(storage: storage, trashBytes: 3_000_000_000, pressure: pressure,
                                         devices: devices, settings: AlertSettings(trashLimit: 5_000_000_000),
                                         snoozes: snoozes, now: now + 6 * minute)
        #expect(left.map(\.kind) == [.lowSpace, .memoryPressure, .externalDriveAlmostFull])
        #expect(all.allSatisfy { !$0.title.contains("'") && !$0.message.contains("'") })
    }

    @Test("Alert settings default when missing, and are brought into range")
    func settings() throws {
        let defaults = try JSONDecoder().decode(AlertSettings.self, from: Data("{}".utf8))
        #expect(defaults == AlertSettings())
        #expect(defaults.trashLimit == 2_000_000_000 && defaults.deviceBatteryPercent == 20)
        #expect(defaults.lowSpaceFraction == 0.10 && defaults.pressureMinutes == 5)
        let odd = try JSONDecoder().decode(AlertSettings.self,
                                           from: Data(#"{"pressureMinutes":0,"deviceBatteryPercent":400}"#.utf8))
        #expect(odd.pressureMinutes == 1 && odd.deviceBatteryPercent == 50)
    }
}

@Suite("Mac health")
struct HealthTests {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private let day: TimeInterval = 24 * 60 * 60

    /// A Mac with nothing to say about it.
    private var good: HealthInputs {
        HealthInputs(freeSpaceFraction: 0.5, junkBytes: 0, trashBytes: 0, pendingUpdates: 0, unusedApps: 0,
                     uptime: day, batteryCondition: .normal, hasFullDiskAccess: true, lastScan: now - day)
    }

    private func verdict(_ change: (inout HealthInputs) -> Void) -> HealthVerdict {
        var inputs = good
        change(&inputs)
        return HealthVerdict.judge(inputs, now: now)
    }

    @Test("Nothing to say is Good")
    func allGood() {
        let verdict = HealthVerdict.judge(good, now: now)
        #expect(verdict.health == .good && verdict.reasons.isEmpty)
        #expect(Health.good.title == "Good" && Health.needsTidy.title == "Needs a Tidy")
        #expect(Health.needsAttention.title == "Needs Attention")
    }

    @Test("Under 10% free needs attention")
    func space() {
        #expect(verdict { $0.freeSpaceFraction = 0.099 }.health == .needsAttention)
        #expect(verdict { $0.freeSpaceFraction = 0.099 }.reasons.first?.text.contains("only 9%") == true)
        #expect(verdict { $0.freeSpaceFraction = 0.004 }.reasons.first?.text.contains("less than 1%") == true)
        #expect(verdict { $0.freeSpaceFraction = 0.10 }.health == .good)
        #expect(verdict { $0.freeSpaceFraction = nil }.health == .good)
    }

    @Test("Missing Full Disk Access, and a battery that needs servicing, need attention")
    func attention() {
        #expect(verdict { $0.hasFullDiskAccess = false }.reasons.map(\.kind) == [.fullDiskAccess])
        #expect(verdict { $0.hasFullDiskAccess = false }.health == .needsAttention)
        #expect(verdict { $0.batteryCondition = .serviceRecommended }.health == .needsAttention)
        #expect(verdict { $0.batteryCondition = .unknown }.health == .good)
        #expect(verdict { $0.batteryCondition = nil }.health == .good)
    }

    @Test("Junk from 1 GB and a Trash over 2 GB need a tidy")
    func junkAndTrash() {
        #expect(verdict { $0.junkBytes = 1_000_000_000 }.reasons.map(\.kind) == [.junk])
        #expect(verdict { $0.junkBytes = 999_999_999 }.health == .good)
        #expect(verdict { $0.trashBytes = 2_000_000_001 }.reasons.map(\.kind) == [.trash])
        #expect(verdict { $0.trashBytes = 2_000_000_000 }.health == .good)
        #expect(verdict { $0.junkBytes = 1_000_000_000 }.health == .needsTidy)
    }

    @Test("Any pending update, and 5 or more unused apps, need a tidy")
    func updatesAndApps() {
        #expect(verdict { $0.pendingUpdates = 1 }.reasons.first?.text == "An app update is waiting.")
        #expect(verdict { $0.pendingUpdates = 3 }.reasons.first?.text == "3 app updates are waiting.")
        #expect(verdict { $0.pendingUpdates = 0 }.health == .good)
        #expect(verdict { $0.unusedApps = 5 }.reasons.map(\.kind) == [.unusedApps])
        #expect(verdict { $0.unusedApps = 4 }.health == .good)
    }

    @Test("Over 7 days without a restart needs a tidy")
    func uptime() {
        #expect(verdict { $0.uptime = 7 * day + 1 }.reasons.map(\.kind) == [.uptime])
        #expect(verdict { $0.uptime = 9 * day }.reasons.first?.text.contains("9 days") == true)
        #expect(verdict { $0.uptime = 7 * day }.health == .good)
        #expect(verdict { $0.uptime = nil }.health == .good)
    }

    @Test("No scan yet, or none for 14 days, needs a tidy")
    func scan() {
        #expect(verdict { $0.lastScan = nil }.reasons.map(\.kind) == [.scan])
        #expect(verdict { $0.lastScan = now - 14 * day }.reasons.first?.text.contains("14 days") == true)
        #expect(verdict { $0.lastScan = now - 14 * day + 1 }.health == .good)
    }

    @Test("The verdict is the most serious reason, and the reasons come most serious first")
    func order() {
        let verdict = verdict {
            $0.junkBytes = 5_000_000_000
            $0.freeSpaceFraction = 0.05
            $0.pendingUpdates = 2
            $0.hasFullDiskAccess = false
        }
        #expect(verdict.health == .needsAttention)
        #expect(verdict.reasons.map(\.kind) == [.lowSpace, .fullDiskAccess, .junk, .updates])
        #expect(verdict.reasons.map(\.level) == [.needsAttention, .needsAttention, .needsTidy, .needsTidy])
        #expect(verdict.reasons.allSatisfy { !$0.text.contains("'") })
        let thresholds = HealthThresholds(junkBytes: 10_000_000_000)
        var inputs = good
        inputs.junkBytes = 5_000_000_000
        #expect(HealthVerdict.judge(inputs, thresholds: thresholds, now: now).health == .good)
    }
}
