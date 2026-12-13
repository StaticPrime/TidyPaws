#if DEBUG
import AppKit
import PuggleLink
import TidyPawsKit

/// Made-up records for Tools and Mac health, for `-TPSnapshots`.
extension Snapshots {
    /// The panel's verdict on a Mac that could do with a tidy, or on one nearly full.
    static func sampleHealth(_ now: Date, full: Bool = false, tidied: Bool = false) -> HealthVerdict {
        let day: TimeInterval = 24 * 60 * 60
        let inputs = full
            ? HealthInputs(freeSpaceFraction: 0.04, junkBytes: 12_670_000_000, trashBytes: 3_400_000_000,
                           uptime: 23 * day, hasFullDiskAccess: true, lastScan: now - 16 * day)
            : HealthInputs(freeSpaceFraction: 0.27, junkBytes: tidied ? 0 : 12_670_000_000, trashBytes: 1_480_000_000,
                           pendingUpdates: 3, uptime: 2 * day, hasFullDiskAccess: true, lastScan: now - 60)
        return HealthVerdict.judge(inputs, now: now)
    }

    /// HealthyPaws protecting the Mac, with a Quick Scan two days ago that found nothing.
    static func sampleProtection(_ now: Date, threats: Int = 0) -> HealthyPawsStatus {
        HealthyPawsStatus(version: "1.1.0", protectionOn: true, isReady: true, definitionsDate: now - 20 * 3600,
                          definitionsCheckedAt: now - 3600, fullDiskAccess: true, canQuickScan: true, isScanning: false,
                          lastScan: LinkScanSummary(name: "Quick Scan", finished: now - 2 * 86400, threats: threats),
                          openThreats: threats)
    }

    /// Deep Clean's Protection card and Settings' Integrations tab, for each way HealthyPaws can stand.
    static func protectionShots(tidied: HelperSnapshot, results: [ToolResults], apps: AppInventory, now: Date) -> [Shot] {
        let settings = NSSize(width: 540, height: 520)
        var older = sampleProtection(now)
        older.canQuickScan = nil
        return [
            Shot(name: "deepclean-protection-unlinked", snapshot: tidied, results: results, page: .deepClean, apps: apps,
                 speed: sampleSpeed(now), protection: .answered(sampleProtection(now))),
            Shot(name: "deepclean-protection-threats", snapshot: tidied, results: results, page: .deepClean, apps: apps,
                 speed: sampleSpeed(now), protection: .answered(sampleProtection(now, threats: 2)), linked: true),
            Shot(name: "deepclean-protection-none", snapshot: tidied, results: results, page: .deepClean, apps: apps,
                 speed: sampleSpeed(now), protection: .notInstalled),
            Shot(name: "settings-integrations", snapshot: tidied, size: settings,
                 protection: .answered(sampleProtection(now)), linked: true, settings: .integrations),
            Shot(name: "settings-integrations-older", snapshot: tidied, size: settings,
                 protection: .answered(older), settings: .integrations),
            Shot(name: "settings-integrations-none", snapshot: tidied, size: settings, protection: .notInstalled,
                 settings: .integrations),
            Shot(name: "settings-menubar", snapshot: tidied, size: settings, settings: .menuBar),
            Shot(name: "settings-general", snapshot: tidied, size: settings, settings: .general),
            Shot(name: "about", snapshot: tidied, size: NSSize(width: 320, height: 470), about: true),
            Shot(name: "splash", snapshot: tidied, size: SplashWindowController.size, splash: true),
            Shot(name: "splash-updating", snapshot: tidied, size: SplashWindowController.size, splash: true,
                 splashUpdate: .downloading(version: "1.1.0", received: 9_400_000, size: 23_800_000)),
        ]
    }

    static func toolsShots(ready: HelperSnapshot, scanned: HelperSnapshot, results: [ToolResults], apps: AppInventory,
                           now: Date, small: NSSize) -> [Shot] {
        var walked = scanned
        walked.spaceMap = SpaceMapSummary(root: "/", name: "Macintosh HD", walkedAt: now - 2 * 3600, revision: 0,
                                          bytes: 712_000_000_000, cloudBytes: 0)
        walked.cloudMeasuredAt = now - 26 * 3600
        walked.appUpdatesAt = now - 3 * 3600
        let speed = sampleSpeed(now)
        let starred = [Tool.systemJunk.rawValue, Tool.updater.rawValue, Tool.duplicates.rawValue].joined(separator: ",")
        return [
            Shot(name: "tools", snapshot: ready, page: .tools),
            Shot(name: "tools-scanned", snapshot: walked, results: results, page: .tools, apps: apps, speed: speed,
                 favorites: starred),
            Shot(name: "tools-search", snapshot: walked, results: results, page: .tools, apps: apps, speed: speed,
                 toolsSearch: "cache"),
            Shot(name: "tools-nothing", snapshot: ready, page: .tools, toolsSearch: "fonts"),
            Shot(name: "tools-small", snapshot: walked, results: results, page: .tools, apps: apps, size: small,
                 speed: speed, favorites: starred),
        ]
    }
}
#endif
