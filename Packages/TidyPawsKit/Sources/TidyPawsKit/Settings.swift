import Foundation

/// What the person has chosen. Every field has a default, so settings saved by an older version still read.
public struct TidySettings: Codable, Sendable, Equatable {
    /// Whether the Helper opens at login. It never removes anything by itself either way: only Clean in the window
    /// does, once the person has confirmed.
    public var startAtLogin = true
    /// The broom in the menu bar.
    public var showsMenuBarIcon = true
    /// When the Helper looks for junk by itself, to say what it found. Off until the person sets it.
    public var schedule = ScanSchedule()
    /// Whether the Helper notices apps being removed, and says what each left behind. It only says so.
    public var watchesApps = true
    /// Whether the Helper reminds the person to clean the screen every two weeks. It only reminds: Screen Cleaning
    /// starts when they click Start in TidyPaws.
    public var remindsToCleanScreen = false
    /// When Screen Cleaning was last used, so the reminder counts from then.
    public var screenCleanedAt: Date?
    /// Items, folders and apps the person asked TidyPaws to leave alone: never offered again, by any tool.
    public var ignored: [String] = []
    /// Where Clutter looks: the home folder when nil, or a folder or drive the person chose.
    public var clutterFolder: String?
    /// Large & Old Files offers nothing smaller than this.
    public var largeFileMinimum: Int64 = LargeFilesScanner.defaultMinimumSize
    /// Duplicates leaves out files smaller than this.
    public var duplicateMinimum: Int64 = DuplicateFinder.defaultMinimumSize
    /// How alike Similar Images' pictures have to be to be grouped.
    public var similarityLevel = SimilarityLevel.standard
    /// When the menu bar's alerts speak up.
    public var alerts = AlertSettings()
    /// The alerts turned off: nothing is said about these at all.
    public var alertsOff: Set<MonitorAlert.Kind> = []
    /// The menu bar panel's sections left out of it.
    public var hiddenPanelSections: Set<PanelSection> = []

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = TidySettings()
        startAtLogin = try container.decodeIfPresent(Bool.self, forKey: .startAtLogin) ?? defaults.startAtLogin
        showsMenuBarIcon = try container.decodeIfPresent(Bool.self, forKey: .showsMenuBarIcon) ?? defaults.showsMenuBarIcon
        schedule = try container.decodeIfPresent(ScanSchedule.self, forKey: .schedule) ?? defaults.schedule
        watchesApps = try container.decodeIfPresent(Bool.self, forKey: .watchesApps) ?? defaults.watchesApps
        remindsToCleanScreen = try container.decodeIfPresent(Bool.self, forKey: .remindsToCleanScreen)
            ?? defaults.remindsToCleanScreen
        screenCleanedAt = try? container.decodeIfPresent(Date.self, forKey: .screenCleanedAt)
        ignored = try container.decodeIfPresent([String].self, forKey: .ignored) ?? defaults.ignored
        clutterFolder = try container.decodeIfPresent(String.self, forKey: .clutterFolder)
        largeFileMinimum = try container.decodeIfPresent(Int64.self, forKey: .largeFileMinimum) ?? defaults.largeFileMinimum
        duplicateMinimum = try container.decodeIfPresent(Int64.self, forKey: .duplicateMinimum) ?? defaults.duplicateMinimum
        similarityLevel = (try? container.decodeIfPresent(SimilarityLevel.self, forKey: .similarityLevel)) ?? defaults.similarityLevel
        alerts = (try? container.decodeIfPresent(AlertSettings.self, forKey: .alerts)) ?? defaults.alerts
        // An alert or a section a newer version knows of, and this one doesn't, is passed over.
        alertsOff = (try? container.decodeIfPresent([String].self, forKey: .alertsOff))
            .map { Set($0.compactMap(MonitorAlert.Kind.init(rawValue:))) } ?? defaults.alertsOff
        hiddenPanelSections = (try? container.decodeIfPresent([String].self, forKey: .hiddenPanelSections))
            .map { Set($0.compactMap(PanelSection.init(rawValue:))) } ?? defaults.hiddenPanelSections
    }

    /// Whether the menu bar says anything about this kind of alert.
    public func alertIsOn(_ kind: MonitorAlert.Kind) -> Bool { !alertsOff.contains(kind) }

    /// Whether the menu bar panel shows this section.
    public func shows(_ section: PanelSection) -> Bool { !hiddenPanelSections.contains(section) }

    /// Whether `path` is on the Ignore List, or inside something that is.
    public func isIgnored(_ path: String) -> Bool {
        ignored.contains { path == $0 || path.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
    }
}

/// A section of the menu bar panel, which Settings can leave out.
public enum PanelSection: String, Codable, Sendable, CaseIterable, Identifiable {
    case health, storage, memory, processor, diskActivity, network, battery, deviceBatteries

    public var id: Self { self }

    public var title: String {
        switch self {
        case .health: "Mac Health"
        case .storage: "Storage"
        case .memory: "Memory"
        case .processor: "Processor"
        case .diskActivity: "Disk Activity"
        case .network: "Network"
        case .battery: "Battery"
        case .deviceBatteries: "Device Batteries"
        }
    }
}
