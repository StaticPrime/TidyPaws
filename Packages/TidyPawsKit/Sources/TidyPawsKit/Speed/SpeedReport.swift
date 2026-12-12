import Foundation

/// What Speed found when it last looked: which maintenance tasks a check suggests, what starts by itself, and Time
/// Machine's snapshots on the startup disk.
public struct SpeedReport: Codable, Sendable, Equatable {
    public var tasks: [MaintenanceStatus]
    public var items: [BackgroundItem]
    /// Oldest first; nil when tmutil couldn't say.
    public var snapshots: [LocalSnapshot]?
    public var lookedAt: Date

    public init(tasks: [MaintenanceStatus], items: [BackgroundItem], snapshots: [LocalSnapshot]?, lookedAt: Date) {
        self.tasks = tasks
        self.items = items
        self.snapshots = snapshots
        self.lookedAt = lookedAt
    }

    /// Each task as a check found it.
    public static func tasks(_ check: MaintenanceCheck) -> [MaintenanceStatus] {
        MaintenanceTask.allCases.map { MaintenanceStatus(task: $0, suggested: $0.suggested(check), notes: $0.notes(check)) }
    }

    /// What starts by itself, as Speed shows it: macOS's own, which only macOS should change, are left out, and what
    /// the never-touch list keeps is marked, so it's never offered for removing.
    public static func shown(_ items: [BackgroundItem], neverTouch: NeverTouch? = nil) -> [BackgroundItem] {
        items.filter { item in
            let label = BackgroundItems.withoutTeam(item.label).lowercased()
            return !label.hasPrefix("com.apple.") || item.scope == .insideApp
        }.map { item in
            guard let neverTouch else { return item }
            var marked = item
            marked.isProtected = ([item.path] + [item.helperTool].compactMap(\.self)).contains {
                neverTouch.reason(for: $0) != nil
            }
            return marked
        }
    }
}

/// A maintenance task, and whether a check suggests it now.
public struct MaintenanceStatus: Codable, Sendable, Equatable, Identifiable {
    public var task: MaintenanceTask
    public var suggested: Bool
    public var notes: [String]

    public var id: MaintenanceTask { task }

    public init(task: MaintenanceTask, suggested: Bool = false, notes: [String] = []) {
        self.task = task
        self.suggested = suggested
        self.notes = notes
    }
}

/// An app and the programs it runs, with what they use together: an app's helpers count as the app's, as Activity
/// Monitor's own lists can't show.
public struct HeavyApp: Codable, Sendable, Equatable, Identifiable {
    /// The app's path.
    public var path: String
    public var name: String
    /// Every program of the app's that's running: the app's own first.
    public var pids: [Int32]
    public var memory: UInt64
    /// Processor used since the last read, where 1 is one core kept busy; nil on the first read.
    public var cpu: Double?

    public var id: String { path }

    public init(path: String, name: String, pids: [Int32], memory: UInt64, cpu: Double?) {
        self.path = path
        self.name = name
        self.pids = pids
        self.memory = memory
        self.cpu = cpu
    }

    /// The running apps, each with its helpers, most memory first. Only programs inside an app count, and only apps
    /// someone opens: macOS's own parts, in `/System/Library`, and the apps in `leaving` (TidyPaws itself) are left out.
    public static func group(_ snapshot: ProcessSnapshot, leaving: Set<String> = []) -> [HeavyApp] {
        var byApp: [String: HeavyApp] = [:]
        for process in snapshot.processes {
            guard let app = process.app, !app.hasPrefix("/System/Library/"), !leaving.contains(app) else { continue }
            let own = process.path.hasPrefix(app + "/Contents/MacOS/")
            var heavy = byApp[app] ?? HeavyApp(path: app, name: ((app as NSString).lastPathComponent as NSString)
                .deletingPathExtension, pids: [], memory: 0, cpu: nil)
            if own { heavy.pids.insert(process.pid, at: 0) } else { heavy.pids.append(process.pid) }
            heavy.memory += process.memory
            if let cpu = process.cpu { heavy.cpu = (heavy.cpu ?? 0) + cpu }
            byApp[app] = heavy
        }
        return byApp.values.sorted { $0.memory != $1.memory ? $0.memory > $1.memory : $0.path < $1.path }
    }
}
