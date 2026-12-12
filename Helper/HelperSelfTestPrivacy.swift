#if DEBUG
import Foundation
import TidyPawsKit

extension HelperSelfTest {
    /// Looks at what Privacy offers, as the window's scan does, and checks the scan changed nothing: every file a find
    /// names, and every browser database, has the same size and date afterwards. Without Full Disk Access only macOS's
    /// own lists are looked at: macOS 27 tells the person when an app without it reaches into a browser's folder.
    static func privacy(environment: PathEnvironment) -> Bool {
        var ok = true
        let start = Date()
        let scanner = PrivacyScanner(home: environment.home, cacheFolder: environment.cache, isRunning: HelperCore.isOpen)
        let full = Access.hasFullDiskAccess(home: environment.home)
        let profiles = full ? scanner.browsers() : []
        func look() -> [PrivacyFind] {
            profiles.flatMap { profile in
                PrivacyCategory.categories(for: profile.family).compactMap { scanner.find($0, in: profile) }
            } + PrivacyCategory.categories(for: nil).compactMap { scanner.find($0, in: nil) }
        }
        let finds = look()
        // What a look reads, noted before a second look and checked after it: each find's files, and each profile's
        // databases beside them. Not a browser that's open, which writes its own files as it likes.
        let quit = profiles.filter { scanner.blockedBy($0) == nil }
        let watched = Set(finds.filter { $0.blockedBy == nil }.flatMap(\.paths) + quit.flatMap { profile in
            ["History", "Cookies", "places.sqlite", "cookies.sqlite", "favicons.sqlite", "History.db"]
                .map { profile.path + "/" + $0 }
        } + [environment.home + "/Library/Preferences/com.apple.finder.plist",
             environment.home + "/Library/Preferences/com.apple.LaunchServices.QuarantineEventsV2"])
        let before = stamps(watched)
        let again = look()
        let after = stamps(watched)

        let groups = PrivacyResults.groups(finds, home: environment.home, cache: environment.cache)
        let results = ToolResults(tool: .privacy, groups: groups, unreadable: scanner.blockedFolders())
        print("\nPrivacy: \(Sizes.text(results.bytes)) in \(results.itemCount) items, "
            + "\(profiles.count) browser profiles\(full ? "" : " (browsers left out: no Full Disk Access)"), "
            + "in \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
        for group in groups {
            print("  \(group.title): \(Sizes.text(group.bytes))\(group.description.contains("syncs") ? " (syncs history)" : "")")
            for item in group.items {
                let marks = [item.note, item.blockedBy.map { "quit \($0) first" }, item.selected ? nil : "not ticked"]
                    .compactMap(\.self)
                print("    \(item.name)" + (marks.isEmpty ? "" : "  [\(marks.joined(separator: ", "))]"))
            }
        }
        if !results.unreadable.isEmpty { print("  Couldn’t look in \(results.unreadable.count) folders") }

        for (path, stamp) in before where after[path] != stamp {
            print("  FAILED: scanning changed \(path)")
            ok = false
        }
        for find in finds where find.category.isOptIn && find.selected {
            print("  FAILED: \(find.category.title) is ticked to begin with, though it’s never meant to be")
            ok = false
        }
        for find in finds where find.blockedBy != nil && find.selected {
            print("  FAILED: \(find.category.title) of \(find.blockedBy ?? "") is ticked while it’s open")
            ok = false
        }
        let never = PrivacyNeverTouch(home: environment.home)
        for find in finds {
            for path in find.paths where find.category.kind == .files {
                if let reason = never.reason(for: path) {
                    print("  FAILED: \(find.category.title) offers \(path): \(reason)")
                    ok = false
                }
            }
        }
        if Set(again.map(\.id)) != Set(finds.map(\.id)) {
            // A browser can write between two looks; only say so.
            print("  (A second look found \(again.count) items, the first \(finds.count): a browser is writing.)")
        }
        return ok
    }

    /// Each path's size and date, where it's there.
    private static func stamps(_ paths: Set<String>) -> [String: String] {
        var stamps: [String: String] = [:]
        for path in paths {
            var info = stat()
            guard lstat(path, &info) == 0 else { continue }
            stamps[path] = "\(info.st_size) \(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)"
        }
        return stamps
    }
}
#endif
