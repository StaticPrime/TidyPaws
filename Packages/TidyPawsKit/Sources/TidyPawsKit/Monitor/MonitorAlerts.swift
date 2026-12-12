import Foundation

/// Something the menu bar tells the person about without being asked.
public struct MonitorAlert: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case lowSpace, trashOverLimit, memoryPressure, deviceBatteryLow, externalDriveAlmostFull
    }

    public var kind: Kind
    /// The drive or device it's about, when there can be more than one.
    public var subject: String?
    public var title: String
    public var message: String

    public init(kind: Kind, subject: String? = nil, title: String, message: String) {
        self.kind = kind
        self.subject = subject
        self.title = title
        self.message = message
    }

    /// What it's snoozed by: one drive's or device's alert can be snoozed without the others'.
    public var id: String { subject.map { "\(kind.rawValue):\($0)" } ?? kind.rawValue }
}

/// When each alert speaks up. Every field has a default, and a value out of range is brought back into it.
public struct AlertSettings: Codable, Sendable, Equatable {
    /// The startup disk is low below this share free.
    public var lowSpaceFraction: Double
    /// The Trash is worth emptying above this many bytes.
    public var trashLimit: Int64
    /// Memory pressure has to last this many minutes before it's mentioned, so a moment's burst isn't.
    public var pressureMinutes: Int
    /// A device's battery is low below this percentage.
    public var deviceBatteryPercent: Int
    /// An external drive is almost full below this share free.
    public var externalFullFraction: Double

    public init(lowSpaceFraction: Double = 0.10, trashLimit: Int64 = 2_000_000_000, pressureMinutes: Int = 5,
                deviceBatteryPercent: Int = 20, externalFullFraction: Double = 0.10) {
        self.lowSpaceFraction = min(max(lowSpaceFraction, 0.01), 0.5)
        self.trashLimit = max(trashLimit, 100_000_000)
        self.pressureMinutes = min(max(pressureMinutes, 1), 120)
        self.deviceBatteryPercent = min(max(deviceBatteryPercent, 1), 50)
        self.externalFullFraction = min(max(externalFullFraction, 0.01), 0.5)
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = AlertSettings()
        self.init(lowSpaceFraction: try container.decodeIfPresent(Double.self, forKey: .lowSpaceFraction)
                      ?? defaults.lowSpaceFraction,
                  trashLimit: try container.decodeIfPresent(Int64.self, forKey: .trashLimit) ?? defaults.trashLimit,
                  pressureMinutes: try container.decodeIfPresent(Int.self, forKey: .pressureMinutes)
                      ?? defaults.pressureMinutes,
                  deviceBatteryPercent: try container.decodeIfPresent(Int.self, forKey: .deviceBatteryPercent)
                      ?? defaults.deviceBatteryPercent,
                  externalFullFraction: try container.decodeIfPresent(Double.self, forKey: .externalFullFraction)
                      ?? defaults.externalFullFraction)
    }
}

/// How long memory pressure has lasted. The Helper records each reading; a gap longer than `longestGap`, as while
/// the Mac was asleep, starts the count again, since nothing is known of what happened in it.
public struct PressureHistory: Codable, Sendable, Equatable {
    /// When the pressure last rose above normal and stayed there.
    public private(set) var raisedSince: Date?
    public private(set) var lastReading: Date?

    public static let longestGap: TimeInterval = 5 * 60

    public init() {}

    public mutating func record(_ pressure: MemoryPressure, at date: Date) {
        if let lastReading, date.timeIntervalSince(lastReading) > Self.longestGap || date < lastReading {
            raisedSince = nil
        }
        raisedSince = pressure > .normal ? raisedSince ?? date : nil
        lastReading = date
    }

    /// How long it has lasted at `now`; nil when it's normal, or the last reading is too old to go by.
    public func duration(at now: Date) -> TimeInterval? {
        guard let raisedSince, let lastReading, now.timeIntervalSince(lastReading) <= Self.longestGap else { return nil }
        return max(now.timeIntervalSince(raisedSince), 0)
    }
}

/// How long an alert is put off for.
public enum SnoozeLength: String, Codable, Sendable, CaseIterable {
    case day, threeDays, week, forever

    public var title: String {
        switch self {
        case .day: "For a Day"
        case .threeDays: "For 3 Days"
        case .week: "For a Week"
        case .forever: "Don’t Show Again"
        }
    }

    /// nil for forever.
    public var duration: TimeInterval? {
        switch self {
        case .day: 24 * 60 * 60
        case .threeDays: 3 * 24 * 60 * 60
        case .week: 7 * 24 * 60 * 60
        case .forever: nil
        }
    }
}

/// The alerts that have been put off, by alert ID, and until when.
public struct AlertSnoozes: Codable, Sendable, Equatable {
    public struct Snooze: Codable, Sendable, Equatable {
        /// nil when it's put off for good.
        public var until: Date?

        public init(until: Date?) {
            self.until = until
        }
    }

    public var snoozed: [String: Snooze]

    public init(snoozed: [String: Snooze] = [:]) {
        self.snoozed = snoozed
    }

    public mutating func snooze(_ id: String, for length: SnoozeLength, now: Date = Date()) {
        snoozed[id] = Snooze(until: length.duration.map { now.addingTimeInterval($0) })
    }

    /// Shows it again from now on.
    public mutating func wake(_ id: String) {
        snoozed[id] = nil
    }

    public func isSnoozed(_ id: String, now: Date = Date()) -> Bool {
        guard let snooze = snoozed[id] else { return false }
        return snooze.until.map { now < $0 } ?? true
    }

    /// Forgets snoozes that are over, so the record doesn't grow.
    public mutating func removeExpired(now: Date = Date()) {
        snoozed = snoozed.filter { $0.value.until.map { now < $0 } ?? true }
    }
}

/// The rules for each alert, as plain functions of what the readers saw, so each can be tested with any figures.
public enum MonitorAlerts {
    /// The startup disk has less than `fraction` of its space usable.
    public static func lowSpace(_ startup: StorageSnapshot.Volume?, fraction: Double = 0.10) -> MonitorAlert? {
        guard let startup, startup.total > 0, startup.freeFraction < fraction else { return nil }
        return MonitorAlert(kind: .lowSpace, title: "Your Mac is running out of space",
                            message: "\(startup.name) has \(bytes(startup.usable)) free. Cleanup can find space to "
                                + "free.")
    }

    /// The Trash holds more than `limit`.
    public static func trashOverLimit(_ trashBytes: Int64, limit: Int64 = 2_000_000_000) -> MonitorAlert? {
        guard trashBytes > limit else { return nil }
        return MonitorAlert(kind: .trashOverLimit, title: "The Trash is getting full",
                            message: "It holds \(bytes(trashBytes)). Emptying it frees that space.")
    }

    /// Memory pressure has stayed above normal for at least `minutes`.
    public static func memoryPressure(_ history: PressureHistory, minutes: Int = 5, now: Date = Date())
        -> MonitorAlert? {
        guard let lasted = history.duration(at: now), lasted >= TimeInterval(minutes * 60) else { return nil }
        return MonitorAlert(kind: .memoryPressure, title: "Your Mac is short of memory",
                            message: "It has been for \(Int(lasted / 60)) minutes. Quitting apps you aren’t using "
                                + "gives memory back.")
    }

    /// Each device whose battery is below `percent`.
    public static func deviceBatteriesLow(_ devices: [DeviceBattery], percent: Int = 20) -> [MonitorAlert] {
        devices.filter { $0.percent < percent }.map { device in
            MonitorAlert(kind: .deviceBatteryLow, subject: device.id, title: "\(device.name) battery is low",
                         message: "It has \(device.percent)% left. Charge it soon.")
        }
    }

    /// Each external drive with less than `fraction` of its space usable. Drives that can't be written to, such as
    /// disk images, are always full and aren't mentioned.
    public static func externalDrivesAlmostFull(_ volumes: [StorageSnapshot.Volume], fraction: Double = 0.10)
        -> [MonitorAlert] {
        volumes.filter { $0.isExternal && !$0.isReadOnly && $0.total > 0 && $0.freeFraction < fraction }.map { volume in
            MonitorAlert(kind: .externalDriveAlmostFull, subject: volume.path, title: "\(volume.name) is almost full",
                         message: "It has \(bytes(volume.usable)) free.")
        }
    }

    /// Every alert that applies now and hasn't been snoozed.
    public static func current(storage: StorageSnapshot?, trashBytes: Int64?, pressure: PressureHistory,
                               devices: [DeviceBattery], settings: AlertSettings = AlertSettings(),
                               snoozes: AlertSnoozes = AlertSnoozes(), now: Date = Date()) -> [MonitorAlert] {
        var alerts: [MonitorAlert] = []
        if let alert = lowSpace(storage?.startup, fraction: settings.lowSpaceFraction) { alerts.append(alert) }
        if let trashBytes, let alert = trashOverLimit(trashBytes, limit: settings.trashLimit) { alerts.append(alert) }
        if let alert = memoryPressure(pressure, minutes: settings.pressureMinutes, now: now) { alerts.append(alert) }
        alerts += deviceBatteriesLow(devices, percent: settings.deviceBatteryPercent)
        alerts += externalDrivesAlmostFull(storage?.volumes ?? [], fraction: settings.externalFullFraction)
        return alerts.filter { !snoozes.isSnoozed($0.id, now: now) }
    }

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}
