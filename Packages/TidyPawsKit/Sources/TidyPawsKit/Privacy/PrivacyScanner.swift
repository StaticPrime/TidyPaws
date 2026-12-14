import Foundation

/// What one category found in one browser profile, or in macOS.
public struct PrivacyFind: Codable, Sendable, Equatable, Identifiable {
    /// The category and the profile's folder: what the window sends back to have it cleared.
    public var id: String
    /// The browser profile it's in; nil for macOS's own.
    public var profile: BrowserProfile?
    public var category: PrivacyCategory
    /// What's deleted or emptied, or the database rows are taken out of. Nothing for what a command clears.
    public var paths: [String]
    /// About what deleting it frees. Taking rows out frees what the database shrinks by, which is only known after.
    public var bytes: Int64
    public var files: Int
    /// How many entries there are, where that's quick to count: visits for history, cookies, downloads, events.
    public var rows: Int?
    /// The browser that has to be quit first, while it's open.
    public var blockedBy: String?
    /// Ticked to begin with: never an opt-in category, and never while its browser is open.
    public var selected: Bool
    /// What clearing it runs, in order.
    public var commands: [ToolCommand]

    public init(profile: BrowserProfile?, category: PrivacyCategory, paths: [String], bytes: Int64 = 0, files: Int = 0,
                rows: Int? = nil, blockedBy: String? = nil) {
        id = Self.id(category, profile)
        self.profile = profile
        self.category = category
        self.paths = paths
        self.bytes = bytes
        self.files = files
        self.rows = rows
        self.blockedBy = blockedBy
        selected = !category.isOptIn && blockedBy == nil
        commands = category.commands.map(\.command)
    }

    static func id(_ category: PrivacyCategory, _ profile: BrowserProfile?) -> String {
        category.rawValue + ":" + (profile?.path ?? "macOS")
    }
}

/// One thing to clear: a file or folder to delete, or a database to take rows out of.
struct PrivacyTarget: Sendable, Equatable {
    var path: String
    var scope: Rule.Scope
    /// The folder the category works in. Every part of the path below it is checked against what's never touched.
    var root: String
}

/// Finds browsers' profiles and the traces they and macOS keep. It only reads: databases are opened read-only and
/// immutable, so an open browser is never disturbed, and nothing is changed.
public struct PrivacyScanner: Sendable {
    public var home: String
    /// The cache folder macOS keeps for the person in `/var/folders` (`PathEnvironment.cache`), where Quick Look keeps
    /// its thumbnails: given, they're measured.
    public var cacheFolder: String?
    /// Whether an app is open, by bundle ID.
    public var isRunning: @Sendable (String) -> Bool

    public init(home: String = NSHomeDirectory(), cacheFolder: String? = nil,
                isRunning: @escaping @Sendable (String) -> Bool = { _ in false }) {
        self.home = NeverTouch.canonical(home)
        self.cacheFolder = cacheFolder.map(NeverTouch.canonical)
        self.isRunning = isRunning
    }

    var finder: BrowserFinder { BrowserFinder(home: home, isRunning: isRunning) }

    /// Every profile of every browser there is in the home folder.
    public func browsers() -> [BrowserProfile] { finder.profiles() }

    /// The browser's name when it's open, so nothing of it may be cleared.
    public func blockedBy(_ profile: BrowserProfile) -> String? { finder.blockedBy(profile) }

    /// What every category finds in every profile, then in macOS. Only what has something in it is offered.
    public func scan(shouldStop: () -> Bool = { false }) -> [PrivacyFind] {
        var finds: [PrivacyFind] = []
        for profile in browsers() {
            if shouldStop() { return finds }
            let blocked = blockedBy(profile)
            for category in PrivacyCategory.categories(for: profile.family) {
                if let find = find(category, in: profile, blockedBy: blocked) { finds.append(find) }
            }
        }
        for category in PrivacyCategory.categories(for: nil) where !shouldStop() {
            if let find = find(category, in: nil, blockedBy: nil) { finds.append(find) }
        }
        return finds
    }

    /// The folders Privacy looks in that macOS keeps it out of: Safari's need Full Disk Access.
    public func blockedFolders() -> [String] {
        let folders = [home + "/" + BrowserKind.safari.folder, home + "/" + BrowserFinder.safariContainer,
                       home + "/Library/Cookies"]
        return Access.blocked(folders.filter(PrivacyDisk.isFolder))
    }

    /// What one category finds in a profile, or in macOS for nil, if anything.
    public func find(_ category: PrivacyCategory, in profile: BrowserProfile?) -> PrivacyFind? {
        find(category, in: profile, blockedBy: profile.flatMap(blockedBy))
    }

    func find(_ category: PrivacyCategory, in profile: BrowserProfile?, blockedBy: String?) -> PrivacyFind? {
        guard category.family == profile?.family else { return nil }
        let targets = targets(for: category, in: profile)
        switch category.kind {
        case .files, .emptied:
            var paths: [String] = []
            var tally = SpaceTally()
            for target in targets {
                let measured = PrivacyDisk.measure([target.path])
                // A folder whose contents would go, with nothing in it, has nothing to offer.
                if target.scope == .contents, measured.files == 0 { continue }
                if category.kind == .emptied, measured.bytes == 0 { continue }
                paths.append(target.path)
                tally.add(measured)
            }
            guard !paths.isEmpty else { return nil }
            return PrivacyFind(profile: profile, category: category, paths: paths, bytes: tally.bytes, files: tally.files,
                               rows: rows(category, in: profile, immutable: true), blockedBy: blockedBy)
        case .rows:
            guard let database = targets.first, let rows = rows(category, in: profile, immutable: true), rows > 0 else {
                return nil
            }
            return PrivacyFind(profile: profile, category: category, paths: [database.path], rows: rows,
                               blockedBy: blockedBy)
        case .command:
            switch category {
            case .finderRecents:
                guard let rows = rows(category, in: profile, immutable: true), rows > 0 else { return nil }
                return PrivacyFind(profile: nil, category: category, paths: [], rows: rows)
            default:
                // Quick Look's thumbnails can't be counted without asking it, so they're always offered.
                let thumbnails = cacheFolder.map { $0 + "/com.apple.QuickLook.thumbnailcache" }
                    .flatMap { PrivacyDisk.isFolder($0) ? $0 : nil }
                let tally = PrivacyDisk.measure(thumbnails.map { [$0] } ?? [])
                return PrivacyFind(profile: nil, category: category, paths: thumbnails.map { [$0] } ?? [],
                                   bytes: tally.bytes, files: tally.files)
            }
        }
    }

    // MARK: What each category takes

    /// What `category` clears in `profile`, found afresh on disk. The cleaner asks again right before it clears, and
    /// only ever clears what this finds, never a path handed to it from elsewhere.
    func targets(for category: PrivacyCategory, in profile: BrowserProfile?) -> [PrivacyTarget] {
        switch category.family {
        case .chromium: profile.flatMap { chromiumTargets(category, $0) } ?? []
        case .firefox: profile.map { firefoxTargets(category, $0) } ?? []
        case .safari: safariTargets(category)
        case nil: macOSTargets(category)
        }
    }

    static let chromiumCaches = ["Cache", "Code Cache", "GPUCache", "DawnCache", "DawnGraphiteCache", "DawnWebGPUCache",
                                 "ShaderCache", "GrShaderCache", "GraphiteDawnCache"]
    /// Kept once for the whole browser, beside its profiles: offered with its first profile.
    static let chromiumSharedCaches = ["ShaderCache", "GrShaderCache", "GraphiteDawnCache"]

    private func chromiumTargets(_ category: PrivacyCategory, _ profile: BrowserProfile) -> [PrivacyTarget]? {
        guard let kind = BrowserKind.named(profile.browserID), kind.family == .chromium else { return nil }
        let root = finder.folder(of: kind)
        let path = profile.path
        guard path == root || path.hasPrefix(root + "/") else { return nil }
        let list = Targets(root: root)
        switch category {
        case .chromiumHistory:
            return ["History", "Shortcuts", "Network Action Predictor", "Visited Links", "Top Sites", "DIPS"]
                .flatMap { list.database(path + "/" + $0) }
        case .chromiumDownloads:
            return list.rows(path + "/History")
        case .chromiumCookies:
            return ["Cookies", "Network/Cookies", "Extension Cookies"].flatMap { list.database(path + "/" + $0) }
        case .chromiumCache:
            let inside = path == root ? "" : String(path.dropFirst(root.count))
            let caches = kind.caches.map { home + "/" + $0 }
            var targets = Self.chromiumCaches.flatMap { list.contents(path + "/" + $0) }
            if let caches {
                let mirror = Targets(root: caches)
                targets += Self.chromiumCaches.flatMap { mirror.contents(caches + inside + "/" + $0) }
            }
            if path != root, finder.chromiumProfiles(kind).first?.path == path {
                targets += Self.chromiumSharedCaches.flatMap { list.contents(root + "/" + $0) }
            }
            return targets
        case .chromiumSiteData:
            // Extensions keep their databases here too, named for them, and those stay.
            return list.children(of: path + "/IndexedDB") { !$0.hasPrefix("chrome-extension_") }
                + list.contents(path + "/Service Worker/CacheStorage")
                + list.contents(path + "/Service Worker/ScriptCache")
                + list.contents(path + "/File System")
        case .chromiumLocalStorage:
            return list.contents(path + "/Local Storage") + list.contents(path + "/Session Storage")
        case .chromiumLastSession:
            // Vivaldi keeps the sessions people save in the same folder.
            return list.children(of: path + "/Sessions", filesOnly: true) {
                $0.hasPrefix("Session_") || $0.hasPrefix("Tabs_")
            }
        case .chromiumIcons:
            return list.database(path + "/Favicons")
        default:
            return []
        }
    }

    private func firefoxTargets(_ category: PrivacyCategory, _ profile: BrowserProfile) -> [PrivacyTarget] {
        let path = profile.path
        let list = Targets(root: path)
        switch category {
        case .firefoxHistory, .firefoxDownloads:
            return list.rows(path + "/places.sqlite")
        case .firefoxIcons:
            return list.rows(path + "/favicons.sqlite")
        case .firefoxCookies:
            return list.database(path + "/cookies.sqlite")
        case .firefoxCache:
            // Its cache is in Caches, in a folder named as the profile's is in Firefox's own.
            let firefox = home + "/" + BrowserKind.firefox.folder
            let caches = home + "/" + (BrowserKind.firefox.caches ?? "Library/Caches/Firefox")
            let inside = path.hasPrefix(firefox + "/") ? String(path.dropFirst(firefox.count + 1))
                : "Profiles/" + (path as NSString).lastPathComponent
            return Targets(root: caches).contents(caches + "/" + inside + "/cache2") + list.contents(path + "/cache2")
        case .firefoxSiteData:
            // Websites' folders start with their scheme; extensions' with moz-extension, and those stay.
            return list.children(of: path + "/storage/default") { $0.hasPrefix("http") }
        case .firefoxLastSession:
            return list.items(["sessionstore.jsonlz4", "SiteSecurityServiceState.txt", "SiteSecurityServiceState.bin",
                               "AlternateServices.bin", "AlternateServices.txt"].map { path + "/" + $0 })
                + list.children(of: path + "/sessionstore-backups", filesOnly: true) { $0.hasPrefix("recovery") }
        case .firefoxPermissions:
            return list.database(path + "/permissions.sqlite")
        default:
            return []
        }
    }

    private func safariTargets(_ category: PrivacyCategory) -> [PrivacyTarget] {
        let safari = home + "/" + BrowserKind.safari.folder
        let container = home + "/" + BrowserFinder.safariContainer
        let list = Targets(root: safari)
        let inContainer = Targets(root: container)
        switch category {
        case .safariHistory:
            // SafariTabs.db, with open tabs and Tab Groups, is never one of them.
            return list.database(safari + "/History.db")
                + list.items([safari + "/RecentlyClosedTabs.plist", safari + "/TopSites.plist"])
        case .safariDownloads:
            return list.items([safari + "/Downloads.plist"])
        case .safariCookies:
            // Other apps keep their own cookies beside Safari's in ~/Library/Cookies, named for the app: those stay.
            let shared = home + "/Library/Cookies"
            return inContainer.children(of: container + "/Cookies", filesOnly: true) { $0.hasSuffix(".binarycookies") }
                + Targets(root: shared).children(of: shared, filesOnly: true) { Self.isSafariCookies($0) }
        case .safariCache:
            let caches = home + "/Library/Caches"
            return Targets(root: caches).contents(caches + "/com.apple.Safari")
                + inContainer.contents(container + "/Caches/com.apple.Safari")
        case .safariWebsiteData:
            let stores = container + "/WebKit/WebsiteDataStore"
            return inContainer.contents(container + "/WebKit/WebsiteData")
                + PrivacyDisk.names(in: stores).filter { UUID(uuidString: $0) != nil }
                .flatMap { inContainer.contents(stores + "/" + $0) }
                + list.contents(safari + "/LocalStorage") + list.contents(safari + "/Databases")
        case .safariIcons:
            return list.contents(safari + "/Favicon Cache") + list.contents(safari + "/Touch Icons Cache")
                + list.contents(safari + "/Template Icons") + list.database(safari + "/WebpageIcons.db")
        case .safariSavedState:
            let states = home + "/Library/Saved Application State"
            return Targets(root: states).items([states + "/com.apple.Safari.savedState"])
        default:
            return []
        }
    }

    /// Safari's own cookie files in ~/Library/Cookies, from before it kept them in its container: the shared store, and
    /// those named for Safari. Every other app's file there signs it in somewhere.
    static func isSafariCookies(_ name: String) -> Bool {
        name == "Cookies.binarycookies" || (name.hasPrefix("com.apple.Safari") && name.hasSuffix(".binarycookies"))
    }

    static let recentLists: Set<String> = ["com.apple.LSSharedFileList.RecentApplications",
                                           "com.apple.LSSharedFileList.RecentDocuments",
                                           "com.apple.LSSharedFileList.RecentServers"]
    static let shellHistories = [".zsh_history", ".bash_history"]

    private func macOSTargets(_ category: PrivacyCategory) -> [PrivacyTarget] {
        switch category {
        case .recentItems:
            // By name without the extension, which changes between versions of macOS (.sfl2, .sfl3…).
            let lists = home + "/Library/Application Support/com.apple.sharedfilelist"
            let perApp = lists + "/com.apple.LSSharedFileList.ApplicationRecentDocuments"
            let list = Targets(root: lists)
            return list.children(of: lists, filesOnly: true) { name in
                Self.recentLists.contains((name as NSString).deletingPathExtension)
                    && (name as NSString).pathExtension.hasPrefix("sfl")
            } + list.children(of: perApp, filesOnly: true) { ($0 as NSString).pathExtension.hasPrefix("sfl") }
        case .downloadLog:
            let preferences = home + "/Library/Preferences"
            return Targets(root: preferences).rows(preferences + "/com.apple.LaunchServices.QuarantineEventsV2")
        case .shellHistory:
            return Targets(root: home).items(Self.shellHistories.map { home + "/" + $0 }, filesOnly: true)
        case .savedAppState:
            let states = home + "/Library/Saved Application State"
            return Targets(root: states).children(of: states) {
                $0.hasSuffix(".savedState") && $0 != "com.apple.Safari.savedState"
            }
        default:
            return []
        }
    }

    // MARK: Counting

    /// How many entries there are, where that's quick to count; nil where it isn't, or can't be read.
    func rows(_ category: PrivacyCategory, in profile: BrowserProfile?, immutable: Bool) -> Int? {
        let path = profile?.path ?? ""
        func count(_ file: String, _ sql: String) -> Int? { PrivacyDatabase.count(file, sql, immutable: immutable) }
        switch category {
        case .chromiumHistory:
            return count(path + "/History", "SELECT COUNT(*) FROM visits")
        case .chromiumDownloads:
            return count(path + "/History", "SELECT COUNT(*) FROM downloads")
        case .chromiumCookies:
            let counts = ["Cookies", "Network/Cookies", "Extension Cookies"]
                .compactMap { count(path + "/" + $0, "SELECT COUNT(*) FROM cookies") }
            return counts.isEmpty ? nil : counts.reduce(0, +)
        case .firefoxHistory, .firefoxDownloads:
            guard let places = PrivacyDatabase.reading(path + "/places.sqlite", immutable: immutable) else { return nil }
            do {
                try FirefoxPlaces.check(places)
                return try category == .firefoxHistory ? FirefoxPlaces.visits(places) : FirefoxPlaces.downloads(places)
            } catch {
                return nil
            }
        case .firefoxIcons:
            guard let places = PrivacyDatabase.reading(path + "/places.sqlite", immutable: immutable),
                  let keep = try? FirefoxPlaces.bookmarked(places),
                  let favicons = PrivacyDatabase.reading(path + "/favicons.sqlite", immutable: immutable) else {
                return nil
            }
            return try? FirefoxPlaces.icons(favicons, keeping: keep)
        case .firefoxCookies:
            return count(path + "/cookies.sqlite", "SELECT COUNT(*) FROM moz_cookies")
        case .firefoxPermissions:
            return count(path + "/permissions.sqlite", "SELECT COUNT(*) FROM moz_perms")
        case .safariHistory:
            return count(home + "/Library/Safari/History.db", "SELECT COUNT(*) FROM history_visits")
        case .safariDownloads:
            return (PrivacyDisk.propertyList(home + "/Library/Safari/Downloads.plist")?["DownloadHistory"] as? [Any])?
                .count
        case .downloadLog:
            return count(home + "/Library/Preferences/com.apple.LaunchServices.QuarantineEventsV2",
                         "SELECT COUNT(*) FROM LSQuarantineEvent")
        case .finderRecents:
            guard let finder = PrivacyDisk.propertyList(home + "/Library/Preferences/com.apple.finder.plist") else {
                return nil
            }
            let lists = ["FXRecentFolders", "GoToFieldHistory"].map { (finder[$0] as? [Any])?.count ?? 0 }
            let typed = ((finder["GoToField"] as? String) ?? "").isEmpty ? 0 : 1
            return lists.reduce(typed, +)
        default:
            return nil
        }
    }
}

/// Builds the targets in one folder a category works in, taking only real files and folders, never links.
private struct Targets {
    let root: String

    /// Each of these that's there, whole.
    func items(_ paths: [String], filesOnly: Bool = false) -> [PrivacyTarget] {
        paths.filter { path in
            guard let kind = Walker.Item.at(path)?.kind else { return false }
            return kind == .file || (!filesOnly && kind == .folder)
        }.map { PrivacyTarget(path: $0, scope: .item, root: root) }
    }

    /// A database, with its `-journal`, `-wal` and `-shm` files.
    func database(_ path: String) -> [PrivacyTarget] {
        PrivacyDisk.database(path).map { PrivacyTarget(path: $0, scope: .item, root: root) }
    }

    /// A database to take rows out of.
    func rows(_ path: String) -> [PrivacyTarget] {
        PrivacyDisk.isFile(path) ? [PrivacyTarget(path: path, scope: .item, root: root)] : []
    }

    /// What's in a folder, which stays itself, as the browser expects it.
    func contents(_ folder: String) -> [PrivacyTarget] {
        PrivacyDisk.isFolder(folder) ? [PrivacyTarget(path: folder, scope: .contents, root: root)] : []
    }

    /// The items in a folder whose names `matches` takes, each whole.
    func children(of folder: String, filesOnly: Bool = false, _ matches: (String) -> Bool) -> [PrivacyTarget] {
        items(PrivacyDisk.names(in: folder).filter(matches).map { folder + "/" + $0 }, filesOnly: filesOnly)
    }
}
