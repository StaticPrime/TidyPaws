import Foundation

// How the window and TidyPaws Helper talk: one request each way, each a value below as JSON. The Helper lets in only
// TidyPaws' own app, checked by its code signature. The `tidypaws` command has a way in of its own, which only looks.

@objc(TidyHelperService) public protocol HelperService {
    /// Does what a `HelperCommand` asks, and replies with a `HelperReply`.
    func perform(_ command: Data, reply: @escaping @Sendable (Data) -> Void)
}

@objc(TidyHelperClient) public protocol HelperClient {
    /// A `HelperSnapshot`, as things change: about ten times a second during a scan.
    func changed(_ snapshot: Data)
}

public enum Wire {
    public static func encode<T: Encodable>(_ value: T) -> Data { (try? JSONEncoder().encode(value)) ?? Data() }
    public static func decode<T: Decodable>(_ type: T.Type, from data: Data) -> T? { try? JSONDecoder().decode(type, from: data) }
}

public enum HelperCommand: Codable, Sendable, Equatable {
    /// The current snapshot, and from then on every change.
    case watch
    /// Scans with each of these tools in turn.
    case scan([Tool])
    /// Stops the scan or clean-up under way.
    case stop
    /// The tool's last scan, whole.
    case results(Tool)
    /// Removes these items, by id, from each tool's last scan.
    case clean([CleanChoice])
    /// Closes these tools' last scans, and the report of a clean-up for them.
    case dismiss([Tool])
    case activity
    /// Puts back what clean-ups moved to the Trash, by Activity id.
    case putBack(ids: [Int64])
    case change(TidySettings)
    /// Looks again at what macOS lets TidyPaws see, after the person changed it.
    case checkAccess
    case checkForUpdates
    /// Closes the Helper, so the next connection opens it again: after an update, or after Full Disk Access is given.
    case quit
    /// Looks at every app, and what each keeps around the Mac.
    case scanApps
    /// The last look at the apps, whole.
    case apps
    /// What one app keeps around the Mac, by the app's path, measured and grouped for choosing from.
    case appFiles(String)
    /// Removes an app and what was chosen of its files, or just the files.
    case uninstall(AppChoice)
    /// Checks every app for a newer version, online.
    case checkAppUpdates
    /// The last check for app updates.
    case appUpdates
    /// Installs the update the last check found for each of these apps, by path, in turn.
    case installAppUpdates([String])
    /// Large & Old Files' last scan, grouped another way. What's ticked stays ticked, by path.
    case groupLargeFiles(LargeFilesScan.Grouping)
    /// Similar Images' last scan, grouped again at another step from the prints it remembers, and the step kept for the
    /// next scan. What's ticked stays ticked, by path, where the picture is still in a set.
    case matchSimilarImages(SimilarityLevel)
    /// Walks a volume or folder for Space Map, and replies with its top level.
    case mapSpace(String)
    /// One level of the last Space Map walk: a folder and what's directly in it.
    case spaceLevel(String)
    /// Moves what was chosen in Space Map to the Trash, by path.
    case trashFromSpaceMap([String])
    /// Forgets the last Space Map walk.
    case closeSpaceMap
    /// Measures every cloud folder on this Mac.
    case measureCloud
    /// The last measure of the cloud folders.
    case cloudFolders
    /// Removes these files' downloads, by path: they stay in the cloud.
    case removeCloudDownloads([String])
    /// Moves these files in cloud folders to the Trash, by path, which deletes them from the cloud too.
    case trashCloudFiles([String])
    /// Looks at what Speed offers: which maintenance tasks a check suggests, what starts by itself, and Time
    /// Machine's snapshots.
    case lookAtSpeed
    /// Speed's last look.
    case speed
    /// Runs these maintenance tasks in turn, asking for an administrator's password once for those that need it.
    case runMaintenance([MaintenanceTask])
    /// Turns off, turns on or removes what starts by itself, by its path in Speed's last look.
    case changeBackgroundItem(String, BackgroundItemAction)
    /// Deletes these Time Machine snapshots, by stamp.
    case deleteSnapshots([String])

    /// Whether the `tidypaws` command may ask it: only what changes nothing on the Mac.
    public var onlyLooks: Bool {
        switch self {
        case .watch, .scan, .stop, .results, .activity, .checkAccess, .scanApps, .apps, .appFiles, .checkAppUpdates,
             .appUpdates, .groupLargeFiles, .mapSpace, .spaceLevel, .measureCloud, .cloudFolders, .lookAtSpeed,
             .speed: true
        case .clean, .dismiss, .putBack, .change, .checkForUpdates, .quit, .uninstall, .installAppUpdates,
             .trashFromSpaceMap, .closeSpaceMap, .removeCloudDownloads, .trashCloudFiles, .matchSimilarImages,
             .runMaintenance, .changeBackgroundItem, .deleteSnapshots: false
        }
    }
}

/// What to remove from one tool's last scan, by item id.
public struct CleanChoice: Codable, Sendable, Equatable {
    public var tool: Tool
    public var items: [String]
    /// For Duplicates: keep both, and free the space by having each chosen copy share the bytes of the copy that
    /// stays, instead of moving it to the Trash.
    public var sharesSpace: Bool

    public init(tool: Tool, items: [String], sharesSpace: Bool = false) {
        self.tool = tool
        self.items = items
        self.sharesSpace = sharesSpace
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tool = try container.decode(Tool.self, forKey: .tool)
        items = try container.decode([String].self, forKey: .items)
        sharesSpace = try container.decodeIfPresent(Bool.self, forKey: .sharesSpace) ?? false
    }
}

/// An app to uninstall or reset, and what of its files to remove with it, by item id from its `appFiles`.
public struct AppChoice: Codable, Sendable, Equatable {
    /// The app's path.
    public var app: String
    public var items: [String]
    /// Keeps the app and removes only its files: a reset, which starts it afresh.
    public var keepApp: Bool

    public init(app: String, items: [String], keepApp: Bool = false) {
        self.app = app
        self.items = items
        self.keepApp = keepApp
    }
}

/// How things stand.
public struct HelperSnapshot: Codable, Sendable, Equatable {
    public var version: String
    public var access: AccessState
    public var settings: TidySettings
    /// The scan or clean-up under way.
    public var work: WorkProgress?
    /// Each tool's last scan, until it's cleaned or closed.
    public var summaries: [ToolSummary]
    /// The clean-up that last ended, until it's closed.
    public var cleaned: CleanReport?
    /// Goes up whenever Activity changes, so the window knows to read it again.
    public var revision: Int
    /// A newer version of TidyPaws, if the last check found one.
    public var updateAvailable: String?
    /// Why TidyPaws can't clean anything: its rules couldn't be read.
    public var rulesProblem: String?
    /// When the apps were last looked at, so the window knows to read them again.
    public var appsScannedAt: Date?
    /// When apps were last checked for updates, or an update was installed, so the window knows to read them again.
    public var appUpdatesAt: Date?
    /// How many app updates the last check found.
    public var appUpdateCount: Int?
    /// The last Space Map walk, summed up.
    public var spaceMap: SpaceMapSummary?
    /// When the cloud folders were last measured, so the window knows to read them again.
    public var cloudMeasuredAt: Date?
    /// When Speed last looked, or changed something, so the window knows to read it again.
    public var speedAt: Date?
    /// How the Mac stands, as the menu bar's panel says: worked out from what the Helper last read.
    public var health: HealthVerdict?

    public init(version: String = "", access: AccessState = AccessState(), settings: TidySettings = TidySettings(),
                work: WorkProgress? = nil, summaries: [ToolSummary] = [], cleaned: CleanReport? = nil, revision: Int = 0,
                updateAvailable: String? = nil, rulesProblem: String? = nil, appsScannedAt: Date? = nil,
                appUpdatesAt: Date? = nil, appUpdateCount: Int? = nil, spaceMap: SpaceMapSummary? = nil,
                cloudMeasuredAt: Date? = nil, speedAt: Date? = nil, health: HealthVerdict? = nil) {
        self.version = version
        self.access = access
        self.settings = settings
        self.work = work
        self.summaries = summaries
        self.cleaned = cleaned
        self.revision = revision
        self.updateAvailable = updateAvailable
        self.rulesProblem = rulesProblem
        self.appsScannedAt = appsScannedAt
        self.appUpdatesAt = appUpdatesAt
        self.appUpdateCount = appUpdateCount
        self.spaceMap = spaceMap
        self.cloudMeasuredAt = cloudMeasuredAt
        self.speedAt = speedAt
        self.health = health
    }

    public func summary(_ tool: Tool) -> ToolSummary? { summaries.first { $0.tool == tool } }
}

public struct HelperReply: Codable, Sendable {
    /// What went wrong, in words to show; nil when nothing did.
    public var error: String?
    public var snapshot: HelperSnapshot?
    public var results: ToolResults?
    /// What a scan found, tool by tool.
    public var found: [ToolResults]?
    public var cleaned: CleanReport?
    public var activity: ActivityPage?
    public var apps: AppInventory?
    public var appUpdates: AppUpdates?
    /// How each update asked for went.
    public var installed: [UpdateOutcome]?
    /// One level of Space Map.
    public var spaceLevel: SpaceMapLevel?
    /// Each cloud folder, measured.
    public var cloud: [CloudFolderReport]?
    /// Speed's last look.
    public var speed: SpeedReport?
    /// How each maintenance task asked for went.
    public var maintained: [MaintenanceOutcome]?

    public init(error: String? = nil, snapshot: HelperSnapshot? = nil, results: ToolResults? = nil,
                found: [ToolResults]? = nil, cleaned: CleanReport? = nil, activity: ActivityPage? = nil,
                apps: AppInventory? = nil, appUpdates: AppUpdates? = nil, installed: [UpdateOutcome]? = nil,
                spaceLevel: SpaceMapLevel? = nil, cloud: [CloudFolderReport]? = nil, speed: SpeedReport? = nil,
                maintained: [MaintenanceOutcome]? = nil) {
        self.error = error
        self.snapshot = snapshot
        self.results = results
        self.found = found
        self.cleaned = cleaned
        self.activity = activity
        self.apps = apps
        self.appUpdates = appUpdates
        self.installed = installed
        self.spaceLevel = spaceLevel
        self.cloud = cloud
        self.speed = speed
        self.maintained = maintained
    }
}

/// The names the window, the command and the Helper find each other by.
public enum HelperNames {
    public static let machService = TidyIdentifiers.helper
    /// The `tidypaws` command's way in, which only looks.
    public static let toolService = TidyIdentifiers.helper + ".tool"
    public static let launchAgent = "com.pugglesoft.TidyPaws.Helper.plist"
    public static let urlScheme = "tidypaws"

    /// What a code signature must say for either end to listen to the other.
    public static func requirement(identifier: String) -> String {
        "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(TidyIdentifiers.team)\""
    }
}
