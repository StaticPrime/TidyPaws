import AppKit
import TidyPawsKit

/// Privacy: what browsers and macOS keep of what the person has done. The scan only reads, with databases opened
/// read-only, so an open browser is never disturbed; clearing takes only what was ticked, once its browser is quit,
/// and never passwords, autofill, bookmarks, extensions or open tabs.
extension HelperCore {
    /// Whether an app is open, by bundle ID, asked each time: a browser may open or quit between the scan and its turn.
    nonisolated static func isOpen(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    private var privacyScanner: PrivacyScanner {
        PrivacyScanner(home: environment.home, cacheFolder: environment.cache, isRunning: Self.isOpen)
    }

    /// Looks in each browser profile in turn, then at macOS's own lists, as part of a scan of several tools.
    func privacyScan(state: WorkState, before: Int64) async -> ToolResults {
        let scanner = privacyScanner
        let home = environment.home
        let started = Date()
        let (finds, blocked) = await Task.detached(priority: .userInitiated) {
            var finds: [PrivacyFind] = []
            var bytes: Int64 = 0
            func look(_ profile: BrowserProfile?) {
                state.report(profile?.path ?? home + "/Library/Preferences", before + bytes)
                for category in PrivacyCategory.categories(for: profile?.family) {
                    guard let find = scanner.find(category, in: profile) else { continue }
                    finds.append(find)
                    bytes += find.bytes
                }
            }
            for profile in scanner.browsers() where !state.isStopping { look(profile) }
            if !state.isStopping { look(nil) }
            return (finds, scanner.blockedFolders())
        }.value
        privacyFinds = finds
        let groups = PrivacyResults.groups(finds, home: home, cache: environment.cache).compactMap { group in
            var group = group
            group.items.removeAll { settings.isIgnored($0.path) }
            return group.items.isEmpty ? nil : group
        }
        return ToolResults(tool: .privacy, scannedAt: started, groups: groups, unreadable: blocked,
                           isPartial: state.isStopping)
    }

    /// What was chosen of the last scan, and what clears it.
    func privacyClearing(_ ids: [String]) -> (finds: [PrivacyFind], cleaner: PrivacyCleaner) {
        (PrivacyResults.chosen(ids, from: privacyFinds),
         PrivacyCleaner(remover: Remover(neverTouch: neverTouch), runner: .system(environment: environment),
                        isRunning: Self.isOpen))
    }
}
