import Foundation

/// Privacy as one of TidyPaws' tools. Its finds become results the window shows and chooses from as it does every
/// other tool's, with a group for each browser profile and one for macOS, and an item for each kind of trace. Clearing
/// what was chosen of them is one entry in Activity.
public enum PrivacyResults {
    /// The id of macOS's own group.
    public static let macOSGroup = "macOS"

    /// The finds, a group to each profile in the order they came, then macOS's. A browser with more than one profile
    /// names each. `cache` is the cache folder macOS keeps for the person, where Quick Look's thumbnails are.
    public static func groups(_ finds: [PrivacyFind], home: String, cache: String? = nil) -> [ResultGroup] {
        var order: [String] = []
        var grouped: [String: [PrivacyFind]] = [:]
        for find in finds {
            let key = find.profile?.path ?? macOSGroup
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: []].append(find)
        }
        let profiles = Set(finds.compactMap(\.profile))
        let counts = Dictionary(grouping: profiles, by: \.browserID).mapValues(\.count)
        return order.compactMap { key in
            guard let finds = grouped[key], let first = finds.first else { return nil }
            let items = finds.map { item($0, home: home, cache: cache) }
            guard let profile = first.profile else {
                return ResultGroup(id: macOSGroup, title: "macOS",
                                   description: "What macOS keeps of what you’ve opened, downloaded and typed. Your "
                                       + "messages, mail, calls and Screen Time, and Finder’s sidebar, are never touched.",
                                   removal: .delete, needsAdmin: false, items: items, symbol: "laptopcomputer")
            }
            let named = counts[profile.browserID, default: 1] > 1
            return ResultGroup(id: profile.path, title: named ? "\(profile.browser) · \(profile.profile)" : profile.browser,
                               description: about(profile, named: named), removal: .delete, needsAdmin: false,
                               items: items, symbol: profile.family == .safari ? "safari" : "globe")
        }
    }

    /// The browsers, and macOS, these groups are of, each once: a browser's profiles are one.
    public static func places(_ groups: [ResultGroup]) -> [String] {
        var places: [String] = []
        for group in groups {
            let place = group.title.components(separatedBy: " · ")[0]
            if !places.contains(place) { places.append(place) }
        }
        return places
    }

    /// What a profile's group says about it, and when sync may bring its history back.
    static func about(_ profile: BrowserProfile, named: Bool) -> String {
        let whose = named ? "in its “\(profile.profile)” profile" : ""
        var text = "What \(profile.browser) keeps of the websites you’ve visited\(whose.isEmpty ? "" : " " + whose). "
            + "Passwords, autofill, bookmarks, extensions and open tabs are never touched."
        if profile.syncsHistory {
            let browser = profile.browser
            let everywhere = switch profile.family {
            case .safari: "choose History ▸ Clear History in Safari"
            case .firefox: "choose History ▸ Clear Recent History in Firefox"
            case .chromium: "clear browsing data in \(browser)’s own settings"
            }
            text += " \(browser) syncs history with your other devices, so what’s cleared here may come back from "
                + "them. To clear it everywhere, \(everywhere)."
        }
        return text
    }

    /// One find as an item: its id is the find's, which is all the window sends back.
    static func item(_ find: PrivacyFind, home: String, cache: String?) -> ResultItem {
        ResultItem(id: find.id, path: place(find, home: home, cache: cache), name: find.category.title,
                   bytes: find.bytes, files: find.files, modified: nil, selected: find.selected,
                   blockedBy: find.blockedBy, app: find.profile?.bundleID, device: 0, inode: 0,
                   note: find.category.counted(find))
    }

    /// Where a find is, to show it and to leave it out from now on. What a command clears has no file of its own, so
    /// it's where macOS keeps it, and never the home folder, whose every file leaving it out would leave out.
    static func place(_ find: PrivacyFind, home: String, cache: String?) -> String {
        if let first = find.paths.first { return first }
        switch find.category {
        case .finderRecents: return home + "/Library/Preferences/com.apple.finder.plist"
        case .quickLookThumbnails: return (cache ?? home + "/Library/Caches") + "/com.apple.QuickLook.thumbnailcache"
        default: return find.profile?.path ?? home + "/Library/Preferences"
        }
    }

    /// The finds an item's ids name, from the last scan, each once.
    public static func chosen(_ ids: [String], from finds: [PrivacyFind]) -> [PrivacyFind] {
        let wanted = Set(ids)
        return finds.filter { wanted.contains($0.id) }
    }

    /// Clears what was chosen, as one entry in Activity written before anything is cleared, and says how it went.
    public static func clear(_ finds: [PrivacyFind], with cleaner: PrivacyCleaner, ledger: Ledger?,
                             progress: (String, Int64) -> Void = { _, _ in },
                             shouldStop: () -> Bool = { false }) throws -> CleanReport {
        let planned = finds.map { find in
            "\(find.profile.map(\.browser) ?? "macOS"): \(find.category.title)"
        }
        let entry = try ledger?.begin(tool: .privacy, planned: planned)
        let outcome = cleaner.clean(finds, progress: progress, shouldStop: shouldStop)
        let report = report(outcome)
        if let entry { try ledger?.finish(entry, report: report, trashed: []) }
        return report
    }

    /// How clearing went, as a clean-up's report. Emptied files count as removed: what they held is gone.
    public static func report(_ outcome: PrivacyOutcome) -> CleanReport {
        CleanReport(tools: [.privacy], freed: outcome.freed, removedFiles: outcome.removedFiles + outcome.emptiedFiles,
                    skipped: outcome.skipped, cleared: outcome.cleared.count)
    }
}

extension PrivacyCategory {
    /// The category of one of Privacy's items, from its id.
    public init?(item id: String) {
        guard let colon = id.firstIndex(of: ":") else { return nil }
        self.init(rawValue: String(id[..<colon]))
    }

    /// What clearing it does, in a sentence.
    public var clearing: String {
        switch kind {
        case .files: "Deletes it for good. It can’t be put back."
        case .rows: "Takes these entries out and leaves the rest of the database. They can’t be put back."
        case .command: "macOS’s own tools clear it. It can’t be put back."
        case .emptied: "Empties each file and leaves the file itself. What it held can’t be put back."
        }
    }

    /// What one of its entries is called, where they're counted.
    var entry: (one: String, many: String)? {
        switch self {
        case .safariHistory, .chromiumHistory, .firefoxHistory: ("visit", "visits")
        case .safariDownloads, .chromiumDownloads, .firefoxDownloads, .downloadLog: ("download", "downloads")
        case .chromiumCookies, .firefoxCookies: ("cookie", "cookies")
        case .firefoxIcons: ("icon", "icons")
        case .firefoxPermissions: ("website", "websites")
        case .finderRecents: ("entry", "entries")
        default: nil
        }
    }

    /// How much of it a find found, in words: "1,204 visits", or "312 files" where entries aren't counted.
    func counted(_ find: PrivacyFind) -> String? {
        if let rows = find.rows, let entry {
            return "\(rows.formatted()) \(rows == 1 ? entry.one : entry.many)"
        }
        guard find.files > 0 else { return nil }
        return "\(find.files.formatted()) \(find.files == 1 ? "file" : "files")"
    }
}
