#if DEBUG
import AppKit
import TidyPawsKit

/// Made-up records for Privacy, for `-TPSnapshots`.
extension Snapshots {
    /// What Privacy finds on a Mac with Safari, Chrome with two profiles, one syncing, and Firefox left open.
    static func samplePrivacy(_ now: Date) -> ToolResults {
        let home = NSHomeDirectory()
        let support = home + "/Library/Application Support"
        let safari = BrowserProfile(browserID: "safari", browser: "Safari", bundleID: "com.apple.Safari", family: .safari,
                                    profile: "Safari", path: home + "/Library/Safari", syncsHistory: true)
        let personal = BrowserProfile(browserID: "chrome", browser: "Google Chrome", bundleID: "com.google.Chrome",
                                      family: .chromium, profile: "Personal", path: support + "/Google/Chrome/Default",
                                      syncsHistory: false)
        let work = BrowserProfile(browserID: "chrome", browser: "Google Chrome", bundleID: "com.google.Chrome",
                                  family: .chromium, profile: "Work", path: support + "/Google/Chrome/Profile 1",
                                  syncsHistory: true)
        let firefox = BrowserProfile(browserID: "firefox", browser: "Firefox", bundleID: "org.mozilla.firefox",
                                     family: .firefox, profile: "default-release",
                                     path: support + "/Firefox/Profiles/k2x9.default-release", syncsHistory: false)
        func find(_ profile: BrowserProfile?, _ category: PrivacyCategory, _ file: String, bytes: Int64 = 0,
                  files: Int = 0, rows: Int? = nil, open: Bool = false) -> PrivacyFind {
            PrivacyFind(profile: profile, category: category, paths: [(profile?.path ?? home) + "/" + file], bytes: bytes,
                        files: files, rows: rows, blockedBy: open ? profile?.browser : nil)
        }
        let finds = [
            find(safari, .safariHistory, "History.db", bytes: 18_400_000, files: 4, rows: 2_814),
            find(safari, .safariDownloads, "Downloads.plist", bytes: 41_000, files: 1, rows: 37),
            find(safari, .safariCookies, "../Cookies/Cookies.binarycookies", bytes: 4_200_000, files: 1),
            find(safari, .safariCache, "../Caches/com.apple.Safari", bytes: 612_000_000, files: 1_904),
            find(safari, .safariWebsiteData, "../WebKit/WebsiteData", bytes: 148_000_000, files: 611),
            find(safari, .safariIcons, "Favicon Cache", bytes: 22_000_000, files: 88),
            find(personal, .chromiumHistory, "History", bytes: 64_000_000, files: 8, rows: 9_402),
            find(personal, .chromiumDownloads, "History", rows: 212),
            find(personal, .chromiumCookies, "Cookies", bytes: 5_100_000, files: 3, rows: 3_318),
            find(personal, .chromiumCache, "Cache", bytes: 1_240_000_000, files: 6_120),
            find(personal, .chromiumSiteData, "IndexedDB", bytes: 302_000_000, files: 1_417),
            find(personal, .chromiumLocalStorage, "Local Storage", bytes: 46_000_000, files: 212),
            find(personal, .chromiumLastSession, "Sessions", bytes: 4_000_000, files: 4),
            find(personal, .chromiumIcons, "Favicons", bytes: 12_000_000, files: 2),
            find(work, .chromiumHistory, "History", bytes: 22_000_000, files: 8, rows: 3_120),
            find(work, .chromiumCookies, "Cookies", bytes: 2_300_000, files: 3, rows: 1_204),
            find(work, .chromiumCache, "Cache", bytes: 418_000_000, files: 2_380),
            find(firefox, .firefoxHistory, "places.sqlite", rows: 1_240, open: true),
            find(firefox, .firefoxCookies, "cookies.sqlite", bytes: 1_100_000, files: 1, rows: 812, open: true),
            find(firefox, .firefoxCache, "../../../../Caches/Firefox/Profiles/k2x9.default-release/cache2",
                 bytes: 288_000_000, files: 3_904, open: true),
            find(nil, .recentItems, "Library/Application Support/com.apple.sharedfilelist", bytes: 96_000, files: 3),
            PrivacyFind(profile: nil, category: .finderRecents, paths: [], rows: 13),
            find(nil, .quickLookThumbnails, "Library/Caches/com.apple.QuickLook.thumbnailcache", bytes: 214_000_000,
                 files: 4),
            find(nil, .downloadLog, "Library/Preferences/com.apple.LaunchServices.QuarantineEventsV2", rows: 412),
            find(nil, .shellHistory, ".zsh_history", bytes: 180_000, files: 2),
        ]
        return ToolResults(tool: .privacy, scannedAt: now - 30, groups: PrivacyResults.groups(finds, home: home))
    }

    static func privacyShots(ready: HelperSnapshot, now: Date, small: NSSize) -> [Shot] {
        let results = samplePrivacy(now)
        var found = ready
        found.summaries = [results.summary]
        var scanning = ready
        scanning.work = WorkProgress(tool: .privacy, tools: [.privacy], kind: .scanning,
                                     current: NSHomeDirectory() + "/Library/Application Support/Google/Chrome/Profile 1",
                                     bytes: 2_620_000_000, startedAt: now - 2)
        var cleared = ready
        cleared.cleaned = CleanReport(tools: [.privacy], freed: 2_934_000_000, removedFiles: 13_118,
                                      skipped: [Skip(path: NSHomeDirectory() + "/Library/Application Support/Firefox",
                                                     reason: "Firefox is open, so nothing of it was changed. Quit Firefox and clear it again.")],
                                      cleared: 17)
        return [
            Shot(name: "privacy-landing", snapshot: ready, page: .privacy),
            Shot(name: "privacy-scanning", snapshot: scanning, page: .privacy),
            Shot(name: "privacy-found", snapshot: found, results: [results], page: .privacy),
            Shot(name: "privacy-review", snapshot: found, results: [results], page: .privacy, reviewing: .privacy),
            Shot(name: "privacy-review-small", snapshot: found, results: [results], page: .privacy, reviewing: .privacy,
                 size: small),
            Shot(name: "privacy-confirm", snapshot: found, results: [results], page: .privacy, confirm: true,
                 size: NSSize(width: 480, height: 330)),
            Shot(name: "privacy-cleared", snapshot: cleared, page: .privacy),
        ]
    }
}
#endif
