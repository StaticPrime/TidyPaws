import Foundation

/// What the apps on the Mac lay claim to, so what's theirs is never taken for something left behind: their bundle IDs
/// and those of what they carry, their makers (the first two parts of a bundle ID, such as `com.google`), their names,
/// and every file the uninstaller found for them.
public struct InstalledClaims: Sendable {
    private var ids: Set<String> = []
    private var vendors: Set<String> = []
    private var names: Set<String> = []
    private var fileNames: Set<String> = []
    private var paths: Set<String> = []

    public init() {}

    public init(apps: [AppBundle], files: [String] = []) {
        for app in apps { add(app) }
        for path in files { paths.insert(NeverTouch.canonical(path)) }
    }

    public mutating func add(_ app: AppBundle) {
        for id in app.allIDs.map({ $0.lowercased() }) {
            ids.insert(id)
            if let vendor = Self.vendor(id) { vendors.insert(vendor) }
        }
        names.formUnion(AppFileFinder.nameVariants(app).map { $0.lowercased() })
        fileNames.insert(app.fileName.lowercased() + ".app")
    }

    /// `com.google` for `com.google.Chrome.helper`: who made it, by the domain they named it under.
    static func vendor(_ id: String) -> String? {
        let parts = id.lowercased().split(separator: ".")
        guard parts.count >= 3 else { return nil }
        return parts.prefix(2).joined(separator: ".")
    }

    /// Whether an app on the Mac is, or comes from the same maker as, the one with this bundle ID. Without
    /// `sameMaker`, only the app itself or one of its parts counts.
    public func owns(_ id: String, sameMaker: Bool = true) -> Bool {
        let id = id.lowercased()
        if ids.contains(id) { return true }
        if ids.contains(where: { id.hasPrefix($0 + ".") || $0.hasPrefix(id + ".") }) { return true }
        guard sameMaker else { return false }
        return Self.vendor(id).map(vendors.contains) ?? false
    }

    /// Whether an installed app's own files are at, inside or around `path`.
    public func overlaps(_ path: String) -> Bool {
        let path = NeverTouch.canonical(path)
        if paths.contains(path) { return true }
        return paths.contains { $0.hasPrefix(path + "/") || path.hasPrefix($0 + "/") }
    }

    public func isNamed(_ name: String) -> Bool { names.contains(name.lowercased()) }

    /// Whether an app with this file name ("Slack.app") is installed.
    public func hasApp(_ fileName: String) -> Bool { fileNames.contains(fileName.lowercased()) }
}

/// Finds what apps no longer on the Mac left behind: folders and files named after a bundle ID that no installed app
/// has, nor any app from the same maker, nor any app Launch Services knows of anywhere on the Mac; and what Homebrew's
/// lists name for apps that aren't installed, which is offered but never ticked. What changed in the last 30 days is
/// left, as is what Tidy Up's rules name, what tools many apps share keep, and everything the never-touch list, the
/// protected apps and the Ignore List cover. Privileged helpers that launch daemons start, whose app is gone, are
/// offered too; only an administrator may remove them.
public struct LeftoverFinder: Sendable {
    public var environment: PathEnvironment
    public var neverTouch: NeverTouch
    public var settings: TidySettings
    public var casks: CaskBook
    /// Where macOS's folders for everyone are: "" on a Mac, somewhere else in tests.
    public var system: String
    /// Whether Launch Services knows of an app with this bundle ID, outside the Trash.
    public var isRegistered: @Sendable (String) -> Bool
    /// Containers are only looked in with Full Disk Access: macOS asks the person about each one otherwise.
    public var looksInContainers: Bool
    /// The names Tidy Up's rules give in full, such as `org.swift.swiftpm`: what a tool keeps, not an app.
    public var ruleNames: Set<String>
    /// What's changed this recently may still be in use.
    public var quietDays: Int

    public init(environment: PathEnvironment, neverTouch: NeverTouch, settings: TidySettings = TidySettings(),
                casks: CaskBook = .bundled, system: String = "", isRegistered: @escaping @Sendable (String) -> Bool = { _ in false },
                looksInContainers: Bool = true, ruleNames: Set<String> = [], quietDays: Int = 30) {
        self.environment = environment
        self.neverTouch = neverTouch
        self.settings = settings
        self.casks = casks
        self.system = system
        self.isRegistered = isRegistered
        self.looksInContainers = looksInContainers
        self.ruleNames = Set(ruleNames.map { $0.lowercased() })
        self.quietDays = quietDays
    }

    /// Frameworks and services many apps bundle, whose files no one app owns.
    static let shared = [
        "org.sparkle-project.", "com.crashlytics", "com.plausiblelabs.", "io.sentry", "com.github.squirrel", "com.squirrel.",
        "com.electron.", "com.microsoft.autoupdate", "com.google.keystone", "com.google.googleupdater",
        "com.google.softwareupdate", "com.firebase", "io.fabric", "com.segment.", "com.bugsnag", "net.hockeyapp",
        "com.hockeyapp", "com.amplitude", "com.mixpanel", "com.onevcat.kingfisher", "com.apple.", "group.com.apple.",
        "apple.", "systemgroup.",
        // macOS's own, under other names: printing, Shortcuts (once Workflow), the TV app.
        "org.cups.", "is.workflow.", "tvappservices.",
    ]
    /// What a bundle ID of two parts may begin with: `com.docker`, from `group.com.docker`, but not `tvappservices.container`.
    static let domains: Set<String> = ["com", "org", "net", "io", "eu", "de", "co", "app", "dev", "ai", "us", "uk", "fr",
                                       "ch", "nl", "se", "jp", "ru", "me", "info", "tv"]
    /// What follows a name that's a file, not a bundle ID.
    static let fileExtensions: Set<String> = ["plist", "db", "sqlite", "sqlite3", "log", "json", "txt", "lock", "pid",
                                               "cache", "xml", "dat", "bin", "tmp", "data", "storedata"]

    /// A place apps keep things, and how a bundle ID becomes the name of what's in it.
    struct Place {
        var folder: String
        var kind: AppFileKind
        var suffix: String?
        var everyone = false
    }

    var places: [Place] {
        let library = environment.home + "/Library"
        var places = [Place(folder: library + "/Application Support", kind: .supportFiles),
                      Place(folder: library + "/Application Scripts", kind: .supportFiles),
                      Place(folder: library + "/Caches", kind: .caches),
                      Place(folder: library + "/HTTPStorages", kind: .caches),
                      Place(folder: library + "/WebKit", kind: .caches),
                      Place(folder: library + "/Preferences", kind: .preferences, suffix: ".plist"),
                      Place(folder: library + "/Preferences/ByHost", kind: .preferences, suffix: ".plist"),
                      Place(folder: library + "/Saved Application State", kind: .supportFiles, suffix: ".savedState"),
                      Place(folder: library + "/Cookies", kind: .supportFiles, suffix: ".binarycookies"),
                      Place(folder: library + "/Logs", kind: .logs)]
        if looksInContainers { places.append(Place(folder: library + "/Containers", kind: .containers)) }
        let everyone = system + "/Library"
        // Not /Library/Preferences: macOS keeps its own settings there under names like apps', such as printing's.
        places += [Place(folder: everyone + "/Application Support", kind: .supportFiles, everyone: true),
                   Place(folder: everyone + "/Caches", kind: .caches, everyone: true),
                   Place(folder: everyone + "/Logs", kind: .logs, everyone: true)]
        return places
    }

    /// The folders it looks in.
    public var folders: [String] { places.map(\.folder) }

    /// The bundle ID a thing in `place` is named after, if it's named after one.
    func owner(of name: String, in place: Place) -> String? {
        var id = name
        if let suffix = place.suffix {
            guard id.hasSuffix(suffix) else { return nil }
            id.removeLast(suffix.count)
            // Per-Mac preferences end with the Mac's own identifier.
            if place.folder.hasSuffix("/ByHost"), let dot = id.lastIndex(of: "."),
               Rule.isMacIdentifier(id[id.index(after: dot)...]) {
                id = String(id[..<dot])
            }
        }
        guard RuleScanner.looksLikeBundleID(id), id.split(separator: ".").count >= 3,
              let last = id.split(separator: ".").last, !Self.fileExtensions.contains(last.lowercased()) else { return nil }
        return id
    }

    /// Whether something named after `id` is left over: no app on the Mac has it, and it's no one's to keep. With
    /// `sameMaker` off, an app from the same maker doesn't keep it: for an app known to be gone.
    func isLeftover(_ id: String, installed: InstalledClaims, sameMaker: Bool = true) -> Bool {
        let id = Self.plainID(id)
        let lower = id.lowercased()
        let parts = lower.split(separator: ".")
        guard parts.count >= 3 || (parts.count == 2 && Self.domains.contains(String(parts[0]))) else { return false }
        guard !Self.shared.contains(where: { lower.hasPrefix($0) }), !ruleNames.contains(lower), !ProtectedApps.protects(id),
              !installed.owns(id, sameMaker: sameMaker) else { return false }
        // An app Launch Services knows elsewhere, such as on another drive, or one of its parts.
        let named = id.split(separator: ".")
        for count in stride(from: named.count, through: 3, by: -1) where isRegistered(named.prefix(count).joined(separator: ".")) {
            return false
        }
        return true
    }

    /// Whether `path` may be offered at all: there, not a link, readable, and nothing anything protects.
    func accepts(_ path: String) -> Walker.Item? {
        guard let item = Walker.Item.at(path), item.kind != .link, !item.isProtected, !item.isDataless,
              neverTouch.reason(for: path) == nil, !settings.isIgnored(path) else { return nil }
        return item
    }

    /// What every app no longer on the Mac left behind, grouped by the app it was named after, with installers in
    /// `installers` added as a group of their own.
    public func scan(installed: InstalledClaims, now: Date = Date(), progress: (String, Int64) -> Void = { _, _ in },
                     shouldStop: () -> Bool = { false }) -> ToolResults {
        var found: [Found] = []
        var seen = Set<String>()
        var unreadable: [String] = []
        let cutoff = now.addingTimeInterval(-Double(quietDays) * 24 * 60 * 60)
        var total: Int64 = 0
        func take(_ path: String, id: String?, kind: AppFileKind, everyone: Bool, evidence: AppFile.Evidence,
                  app: String) {
            let path = NeverTouch.canonical(path)
            guard !seen.contains(path), !installed.overlaps(path), let top = accepts(path) else { return }
            seen.insert(path)
            var tally = SpaceTally()
            Walker().walk(path, unreadable: { unreadable.append($0) }) { item in
                if item.kind != .folder { tally.addMeasuring(item) }
                return .goOn
            }
            let newest = max(tally.newest ?? top.modified, top.modified)
            guard newest < cutoff else { return }
            total += tally.bytes
            progress(path, total)
            found.append(Found(path: path, id: id, app: app, kind: kind, everyone: everyone, evidence: evidence,
                               bytes: tally.bytes, allocated: tally.allocated, files: tally.files, modified: newest,
                               device: top.device, inode: top.inode))
        }
        let names = CaskNames(casks)
        for place in places {
            if shouldStop() { break }
            let entries: [String]
            do {
                entries = try FileManager.default.contentsOfDirectory(atPath: place.folder)
            } catch {
                if (error as NSError).code != NSFileReadNoSuchFileError { unreadable.append(place.folder) }
                continue
            }
            for name in entries.sorted() where !name.hasPrefix(".") {
                if shouldStop() { break }
                let path = place.folder + "/" + name
                var id = owner(of: name, in: place)
                // A container is the app's that macOS recorded, whatever it's called.
                if place.kind == .containers {
                    id = Self.containerOwner(path) ?? id
                }
                guard let id, isLeftover(id, installed: installed) else { continue }
                take(path, id: id, kind: place.kind, everyone: place.everyone, evidence: .identity,
                     app: names.app(for: id) ?? Self.title(for: id))
            }
        }
        // Privileged helpers, with the launch daemons that start them, whose app is gone.
        for helper in helpers() where isLeftover(helper.id, installed: installed) {
            let app = names.app(for: helper.id) ?? Self.title(for: helper.id)
            take(helper.tool, id: helper.id, kind: .loginItems, everyone: true, evidence: .identity, app: app)
            for daemon in helper.daemons {
                take(daemon, id: helper.id, kind: .loginItems, everyone: true, evidence: .identity, app: app)
            }
        }
        // What Homebrew's lists name for apps that aren't installed, in the person's own folders only. When several
        // lists name the same thing, it's shown with the app it's named like.
        var named: [String: [String]] = [:]
        var order: [String] = []
        for cask in casks.casks where !cask.apps.isEmpty && !cask.apps.contains(where: installed.hasApp) {
            if shouldStop() { break }
            let app = (cask.apps[0] as NSString).deletingPathExtension
            for pattern in cask.paths where pattern.hasPrefix("~/") && CaskBook.usable(pattern) {
                var missing: [String] = []
                for path in PathPattern.expand(pattern, in: environment, unreadable: &missing) {
                    let name = (path as NSString).lastPathComponent
                    let lower = name.lowercased()
                    guard !installed.overlaps(path), !installed.isNamed(name), !installed.isNamed((name as NSString).deletingPathExtension),
                          !Self.shared.contains(where: { lower.hasPrefix($0) }), !ruleNames.contains(lower),
                          !ProtectedApps.protects(name) else { continue }
                    // Named after a bundle ID: then it has to be left over by that too.
                    if let id = Self.idLike(name), !isLeftover(id, installed: installed) { continue }
                    if named[path] == nil { order.append(path) }
                    named[path, default: []].append(app)
                }
            }
        }
        for path in order {
            if shouldStop() { break }
            let apps = named[path] ?? []
            take(path, id: nil, kind: AppFileFinder.kind(of: path, library: environment.home + "/Library",
                                                         everyone: system + "/Library"),
                 everyone: false, evidence: .cask, app: Self.likeliest(apps, for: path))
        }
        return ToolResults(tool: .leftovers, scannedAt: now, groups: Self.groups(found),
                           unreadable: Array(Set(unreadable)).sorted(), isPartial: shouldStop())
    }

    /// Checks again, just before it goes, that what was found is still left over: what's named after a bundle ID still
    /// names no app on the Mac, and what Homebrew's list named still isn't an installed app's. For what an app that
    /// just went left (`goneApp`), an app from the same maker doesn't keep it: the uninstaller found it with that app.
    public func stillLeftOver(_ path: String, installed: InstalledClaims, goneApp: Bool = false) -> Bool {
        let path = NeverTouch.canonical(path)
        guard accepts(path) != nil, !installed.overlaps(path) else { return false }
        let name = (path as NSString).lastPathComponent
        let folder = (path as NSString).deletingLastPathComponent
        let sameMaker = !goneApp
        if let place = places.first(where: { $0.folder == folder }) {
            let id = place.kind == .containers ? Self.containerOwner(path) ?? owner(of: name, in: place) : owner(of: name, in: place)
            if let id { return isLeftover(id, installed: installed, sameMaker: sameMaker) }
        }
        if let helper = helpers().first(where: { $0.tool == path || $0.daemons.contains(path) }) {
            return isLeftover(helper.id, installed: installed, sameMaker: sameMaker)
        }
        if let id = Self.idLike(name) { return isLeftover(id, installed: installed, sameMaker: sameMaker) }
        return !installed.isNamed(name) && !installed.isNamed((name as NSString).deletingPathExtension)
    }

    /// How the groups of what an app that just went left behind begin.
    public static let goneGroup = "leftovers:gone:"

    /// What an app that just went left behind, as the uninstaller found it with the app (`found`), in Leftovers'
    /// groups: one for the person's own and one for what's kept for every account. What the uninstaller would tick
    /// is ticked, even what changed lately: the app was there until now.
    public static func groups(forGone app: String, found: ToolResults) -> [ResultGroup] {
        var mine: [ResultItem] = [], everyone: [ResultItem] = []
        for group in found.groups where group.id != AppFileKind.app.rawValue {
            if group.needsAdmin { everyone += group.items } else { mine += group.items }
        }
        let key = goneGroup + app.lowercased()
        var groups: [ResultGroup] = []
        if !mine.isEmpty {
            groups.append(ResultGroup(id: key, title: app,
                                      description: "What \(app) left behind when it was removed. They go to the Trash.",
                                      removal: .trash, needsAdmin: false, items: mine.sorted { $0.bytes > $1.bytes },
                                      symbol: "puzzlepiece.extension.fill"))
        }
        if !everyone.isEmpty {
            groups.append(ResultGroup(id: key + "-everyone", title: app + " for Every Account",
                                      description: "What \(app) left behind for everyone who uses this Mac when it was removed. They’re deleted, after macOS asks for an administrator’s password.",
                                      removal: .delete, needsAdmin: true, items: everyone.sorted { $0.bytes > $1.bytes },
                                      symbol: "puzzlepiece.extension.fill"))
        }
        return groups
    }

    /// Groups for apps that just went, first, then a scan's groups without what they already hold.
    public static func merge(_ gone: [ResultGroup], into scanned: [ResultGroup]) -> [ResultGroup] {
        let taken = Set(gone.flatMap(\.items).map(\.path))
        let rest = scanned.compactMap { group -> ResultGroup? in
            var group = group
            group.items.removeAll { taken.contains($0.path) }
            return group.items.isEmpty ? nil : group
        }
        return gone + rest
    }

    /// A bundle ID without what app groups and Application Scripts put before it: `group.com.docker` and
    /// `2DC432GLL2.com.openai.sky` are Docker's and OpenAI's.
    static func plainID(_ id: String) -> String {
        var parts = id.split(separator: ".", omittingEmptySubsequences: false)
        if parts.count >= 3, parts[0].count == 10, parts[0].allSatisfy({ $0.isASCII && ($0.isUppercase || $0.isNumber) }) {
            parts.removeFirst()
        }
        if parts.count >= 3, ["group", "groups"].contains(parts[0].lowercased()) { parts.removeFirst() }
        return parts.joined(separator: ".")
    }

    /// A name that's a bundle ID, without what follows it in a file's name.
    static func idLike(_ name: String) -> String? {
        var id = name
        for suffix in [".plist", ".savedState", ".binarycookies"] where id.hasSuffix(suffix) { id.removeLast(suffix.count) }
        guard RuleScanner.looksLikeBundleID(id), id.split(separator: ".").count >= 3, !id.contains(" ") else { return nil }
        return id
    }

    /// The app macOS recorded a container as being for.
    static func containerOwner(_ path: String) -> String? {
        let metadata = path + "/.com.apple.containermanagerd.metadata.plist"
        guard let data = Rule.Condition.contents(of: metadata),
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else { return nil }
        return list["MCMMetadataIdentifier"] as? String
    }

    /// Of the apps whose lists name `path`, the one it's named like: `~/.cursor` is Cursor's, whichever list came first.
    static func likeliest(_ apps: [String], for path: String) -> String {
        let letters = { (text: String) in text.lowercased().filter { $0.isLetter || $0.isNumber } }
        let name = letters((path as NSString).lastPathComponent)
        return apps.first { app in
            let app = letters(app)
            return !app.isEmpty && !name.isEmpty && (name.contains(app) || app.contains(name))
        } ?? apps.first ?? ""
    }

    /// A name for an app known only by its bundle ID: `com.spotify.client` is Spotify, `org.videolan.vlc` is vlc.
    static func title(for id: String) -> String {
        var parts = plainID(id).split(separator: ".").map(String.init)
        let generic: Set<String> = ["app", "client", "desktop", "mac", "macos", "osx", "helper", "agent", "main", "application",
                                    "extension", "widget", "widgets", "shipit", "default", "container", "service",
                                    "services", "launcher", "daemon", "updater", "xpc", "plugin", "login", "loginitem"]
        while parts.count > 2, let last = parts.last, generic.contains(last.lowercased()) { parts.removeLast() }
        // What's left too short to be a name is the maker's: `com.amazonaws.acvc` is Amazonaws.
        let last = parts.last ?? id
        let name = parts.count > 1 && (generic.contains(last.lowercased()) || last.count < 5) ? parts[1] : last
        return name.prefix(1).uppercased() + name.dropFirst()
    }

    /// A privileged helper tool in `/Library/PrivilegedHelperTools`, and the launch daemons that start it.
    struct Helper {
        var id: String
        var tool: String
        var daemons: [String]
    }

    func helpers() -> [Helper] {
        let tools = system + "/Library/PrivilegedHelperTools"
        let daemons = system + "/Library/LaunchDaemons"
        var starts: [String: [String]] = [:]
        for name in (try? FileManager.default.contentsOfDirectory(atPath: daemons)) ?? [] where name.hasSuffix(".plist") {
            let path = daemons + "/" + name
            guard let data = Rule.Condition.contents(of: path),
                  let job = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let program = Rule.Condition.program(of: job),
                  (program as NSString).deletingLastPathComponent == tools else { continue }
            starts[program, default: []].append(path)
        }
        return ((try? FileManager.default.contentsOfDirectory(atPath: tools)) ?? []).sorted().compactMap { name in
            guard let id = Self.idLike(name) else { return nil }
            let tool = tools + "/" + name
            return Helper(id: id, tool: tool, daemons: (starts[tool] ?? []).sorted())
        }
    }

    struct Found {
        var path: String
        var id: String?
        var app: String
        var kind: AppFileKind
        var everyone: Bool
        var evidence: AppFile.Evidence
        var bytes: Int64
        var allocated: Int64
        var files: Int
        var modified: Date
        var device: Int32
        var inode: UInt64
    }

    /// One group for each app, biggest first, and its files for every account in a group of their own.
    static func groups(_ found: [Found]) -> [ResultGroup] {
        var groups: [String: ResultGroup] = [:]
        for item in found {
            let key = item.app.lowercased() + (item.everyone ? "-everyone" : "")
            if groups[key] == nil {
                groups[key] = ResultGroup(
                    id: "leftovers:" + key, title: item.app + (item.everyone ? " for Every Account" : ""),
                    description: "What \(item.app) left behind. It isn’t on this Mac any more, and nothing here has changed for a month."
                        + (item.everyone ? " They’re kept for everyone who uses this Mac, so they’re deleted, after macOS asks for an administrator’s password." : " They go to the Trash."),
                    removal: item.everyone ? .delete : .trash, needsAdmin: item.everyone, items: [],
                    symbol: item.kind == .loginItems ? AppFileKind.loginItems.symbol : "puzzlepiece.extension.fill")
            }
            let name = (item.path as NSString).lastPathComponent
            let sure = item.evidence == .identity
            groups[key]?.items.append(ResultItem(
                id: item.path, path: item.path, name: name, bytes: item.bytes, files: item.files, modified: item.modified,
                selected: sure, app: nil, device: item.device, inode: item.inode,
                note: sure ? nil : "Homebrew’s list for \(item.app) names it, but TidyPaws can’t tell more than that.",
                allocated: item.allocated > item.bytes ? item.allocated : nil))
        }
        return groups.values.sorted { ($0.bytes, $1.title) > ($1.bytes, $0.title) }
    }
}

/// The app each bundle ID and file Homebrew's lists name belongs to, by its name: what's left of an app is shown
/// under the name people knew it by.
struct CaskNames {
    private var byID: [String: String] = [:]

    init(_ book: CaskBook) {
        for cask in book.casks {
            guard let app = cask.apps.first.map({ ($0 as NSString).deletingPathExtension }) else { continue }
            for text in cask.paths.map({ ($0 as NSString).lastPathComponent }) + cask.jobs {
                guard let id = LeftoverFinder.idLike(text), !id.contains("*") else { continue }
                if byID[id.lowercased()] == nil { byID[id.lowercased()] = app }
            }
        }
    }

    func app(for id: String) -> String? {
        let parts = LeftoverFinder.plainID(id).lowercased().split(separator: ".")
        for count in stride(from: parts.count, through: 3, by: -1) {
            if let app = byID[parts.prefix(count).joined(separator: ".")] { return app }
        }
        return nil
    }
}
