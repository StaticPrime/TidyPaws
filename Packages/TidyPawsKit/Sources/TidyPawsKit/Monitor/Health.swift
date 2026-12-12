import Foundation

/// How the Mac stands, in a word, for Home and the menu bar: the most serious of the reasons found.
public enum Health: String, Codable, Sendable, CaseIterable, Comparable {
    case good, needsTidy, needsAttention

    public var title: String {
        switch self {
        case .good: "Good"
        case .needsTidy: "Needs a Tidy"
        case .needsAttention: "Needs Attention"
        }
    }

    private var rank: Int { Self.allCases.firstIndex(of: self)! }
    public static func < (a: Health, b: Health) -> Bool { a.rank < b.rank }
}

/// What the verdict is made from. Each figure is gathered elsewhere and handed in; one that isn't known is left out
/// rather than guessed.
public struct HealthInputs: Codable, Sendable, Equatable {
    /// The startup disk's usable space as a share of it, from 0 to 1.
    public var freeSpaceFraction: Double?
    /// What scans have found to clean since the last clean-up, in bytes.
    public var junkBytes: Int64
    public var trashBytes: Int64
    public var pendingUpdates: Int
    /// Apps not opened for a long while.
    public var unusedApps: Int
    public var uptime: TimeInterval?
    /// nil on a Mac without a battery.
    public var batteryCondition: BatterySnapshot.Condition?
    public var hasFullDiskAccess: Bool
    /// nil when TidyPaws has never scanned.
    public var lastScan: Date?

    public init(freeSpaceFraction: Double? = nil, junkBytes: Int64 = 0, trashBytes: Int64 = 0, pendingUpdates: Int = 0,
                unusedApps: Int = 0, uptime: TimeInterval? = nil, batteryCondition: BatterySnapshot.Condition? = nil,
                hasFullDiskAccess: Bool = true, lastScan: Date? = nil) {
        self.freeSpaceFraction = freeSpaceFraction
        self.junkBytes = junkBytes
        self.trashBytes = trashBytes
        self.pendingUpdates = pendingUpdates
        self.unusedApps = unusedApps
        self.uptime = uptime
        self.batteryCondition = batteryCondition
        self.hasFullDiskAccess = hasFullDiskAccess
        self.lastScan = lastScan
    }
}

/// Where each reason starts to count.
public struct HealthThresholds: Codable, Sendable, Equatable {
    /// Below this share free, the startup disk needs attention.
    public var lowSpaceFraction: Double
    /// Junk worth a tidy.
    public var junkBytes: Int64
    /// A Trash worth emptying, as the menu bar's alert has it.
    public var trashBytes: Int64
    /// Enough unused apps to be worth a look.
    public var unusedApps: Int
    /// Long enough without a restart that one would help.
    public var uptimeDays: Int
    /// Long enough since the last scan that what it found is stale.
    public var scanDays: Int

    public init(lowSpaceFraction: Double = 0.10, junkBytes: Int64 = 1_000_000_000, trashBytes: Int64 = 2_000_000_000,
                unusedApps: Int = 5, uptimeDays: Int = 7, scanDays: Int = 14) {
        self.lowSpaceFraction = lowSpaceFraction
        self.junkBytes = junkBytes
        self.trashBytes = trashBytes
        self.unusedApps = unusedApps
        self.uptimeDays = uptimeDays
        self.scanDays = scanDays
    }
}

/// One reason the Mac isn't simply Good, and how much it matters.
public struct HealthReason: Codable, Sendable, Equatable, Identifiable {
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case lowSpace, junk, trash, updates, unusedApps, uptime, battery, fullDiskAccess, scan
    }

    public var kind: Kind
    public var level: Health
    /// The reason, in a sentence to show.
    public var text: String

    public var id: Kind { kind }

    public init(kind: Kind, level: Health, text: String) {
        self.kind = kind
        self.level = level
        self.text = text
    }
}

/// The verdict and what it rests on, most serious first.
public struct HealthVerdict: Codable, Sendable, Equatable {
    public var health: Health
    public var reasons: [HealthReason]

    public init(health: Health, reasons: [HealthReason]) {
        self.health = health
        self.reasons = reasons
    }

    /// Weighs each input against its threshold. Needs Attention is for what only the person can put right, or what's
    /// about to cause trouble: little space, a worn battery, missing access. Needs a Tidy is for what TidyPaws or a
    /// restart can deal with.
    public static func judge(_ inputs: HealthInputs, thresholds: HealthThresholds = HealthThresholds(),
                             now: Date = Date()) -> HealthVerdict {
        var reasons: [HealthReason] = []
        func add(_ kind: HealthReason.Kind, _ level: Health, _ text: String) {
            reasons.append(HealthReason(kind: kind, level: level, text: text))
        }
        let day: TimeInterval = 24 * 60 * 60
        if let free = inputs.freeSpaceFraction, free < thresholds.lowSpaceFraction {
            // Rounded down, so it never reads as the threshold it's under.
            let percent = Int(max(free, 0) * 100)
            add(.lowSpace, .needsAttention, "Your startup disk has \(percent < 1 ? "less than 1%" : "only \(percent)%") "
                + "of its space free. Your Mac slows down when it’s nearly full.")
        }
        if !inputs.hasFullDiskAccess {
            add(.fullDiskAccess, .needsAttention, "TidyPaws doesn’t have Full Disk Access, so some places can’t be "
                + "checked.")
        }
        if inputs.batteryCondition == .serviceRecommended {
            add(.battery, .needsAttention, "Your battery needs servicing: it doesn’t hold its charge as it should.")
        }
        if inputs.junkBytes >= thresholds.junkBytes {
            add(.junk, .needsTidy, "\(MonitorAlerts.bytes(inputs.junkBytes)) of junk was found since your last tidy.")
        }
        // Over the limit, as the menu bar's alert has it, so the two agree.
        if inputs.trashBytes > thresholds.trashBytes {
            add(.trash, .needsTidy, "The Trash holds \(MonitorAlerts.bytes(inputs.trashBytes)).")
        }
        if inputs.pendingUpdates > 0 {
            add(.updates, .needsTidy, inputs.pendingUpdates == 1 ? "An app update is waiting."
                : "\(inputs.pendingUpdates) app updates are waiting.")
        }
        if inputs.unusedApps >= thresholds.unusedApps {
            add(.unusedApps, .needsTidy, "\(inputs.unusedApps) apps haven’t been opened in a long while.")
        }
        if let uptime = inputs.uptime, uptime > TimeInterval(thresholds.uptimeDays) * day {
            add(.uptime, .needsTidy, "Your Mac hasn’t restarted in \(Int(uptime / day)) days. A restart clears out "
                + "what has built up.")
        }
        if let scanned = inputs.lastScan {
            let days = Int(max(now.timeIntervalSince(scanned), 0) / day)
            if days >= thresholds.scanDays {
                add(.scan, .needsTidy, "Your Mac was last scanned \(days) days ago.")
            }
        } else {
            add(.scan, .needsTidy, "Your Mac hasn’t been scanned yet.")
        }
        let ordered = reasons.enumerated().sorted { a, b in
            a.element.level != b.element.level ? a.element.level > b.element.level : a.offset < b.offset
        }.map(\.element)
        return HealthVerdict(health: ordered.first?.level ?? .good, reasons: ordered)
    }
}
