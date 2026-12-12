import Foundation
import TidyPawsKit

extension AppModel.Page {
    /// The section a tool lives in.
    static func of(_ tool: Tool) -> Self {
        if Tool.cleanup.contains(tool) { return .cleanup }
        if Tool.clutter.contains(tool) { return .clutter }
        if Tool.speed.contains(tool) { return .speed }
        switch tool {
        case .uninstaller, .leftovers, .updater: return .applications
        case .spaceMap: return .spaceMap
        case .cloudFolders: return .cloudFolders
        case .privacy: return .privacy
        default: return .cleanup
        }
    }
}

extension AppModel {
    /// Opens a tool where it lives: its section, at its own part, and at what it found when it found anything.
    func open(_ tool: Tool) {
        go(.of(tool))
        switch tool {
        case .uninstaller:
            appsSection = .uninstaller
        case .leftovers:
            appsSection = .uninstaller
            reviewing = .leftovers
        case .updater:
            openUpdater()
        case .maintenance, .backgroundItems, .heavyApps, .browserTabs, .localSnapshots:
            speedPart = tool
            if speed == nil, snapshot?.work == nil { lookAtSpeed() }
        case .spaceMap, .cloudFolders:
            break
        default:
            if results[tool]?.groups.isEmpty == false { reviewing = tool }
        }
    }

    /// Turns every screen black for wiping. Never while drawing snapshots, which must leave the screen alone.
    func startScreenCleaning() {
        #if DEBUG
        guard !Snapshots.isWanted else { return }
        #endif
        ScreenCleaning.shared.start()
        // The reminder, if it's on, counts its two weeks from now.
        guard var settings = snapshot?.settings else { return }
        settings.screenCleanedAt = Date()
        self.settings = settings
    }

    /// When a tool last looked and what it found, in a line for Tools; nil when nothing it found is kept.
    func lastLook(_ tool: Tool) -> String? {
        guard let snapshot else { return nil }
        func line(_ verb: String, _ date: Date, _ found: String?) -> String {
            ([verb + " " + Words.ago(date).lowercased()] + [found].compactMap { $0 }).joined(separator: " · ")
        }
        switch tool {
        case .uninstaller:
            guard let apps else { return nil }
            return line("Looked", apps.scannedAt, Words.count(apps.apps.count, "app"))
        case .updater:
            guard let checked = snapshot.appUpdatesAt else { return nil }
            let count = snapshot.appUpdateCount ?? 0
            return line("Checked", checked, count == 0 ? "all up to date" : Words.count(count, "update"))
        case .spaceMap:
            guard let walk = snapshot.spaceMap else { return nil }
            return line("Walked", walk.walkedAt, walk.name)
        case .cloudFolders:
            guard let measured = snapshot.cloudMeasuredAt else { return nil }
            return line("Measured", measured, nil)
        case .maintenance:
            guard let speed else { return nil }
            let suggested = speed.tasks.filter(\.suggested).count
            return line("Looked", speed.lookedAt, suggested == 0 ? "nothing suggested" : "\(suggested) suggested")
        case .backgroundItems:
            guard let speed else { return nil }
            return line("Looked", speed.lookedAt, Words.count(speed.items.count, "item"))
        case .localSnapshots:
            guard let speed, let snapshots = speed.snapshots else { return nil }
            return line("Looked", speed.lookedAt, snapshots.isEmpty ? "none on this Mac" : Words.count(snapshots.count, "snapshot"))
        case .heavyApps:
            return "Shows what’s running, as it changes"
        case .browserTabs:
            guard let looks = browserTabs else { return nil }
            let twice = looks.reduce(0) { $0 + $1.duplicates.count }
            return twice == 0 ? "No page open twice" : "\(Words.count(twice, "page")) open more than once"
        default:
            guard let summary = snapshot.summary(tool) else { return nil }
            return line("Scanned", summary.scannedAt, summary.bytes > 0 ? "\(Words.size(summary.bytes)) found" : "nothing found")
        }
    }
}
