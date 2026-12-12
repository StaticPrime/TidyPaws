import Foundation

/// One profile of one browser: where it keeps its traces, and whether sync may bring them back.
public struct BrowserProfile: Codable, Sendable, Equatable, Hashable, Identifiable {
    /// Which browser, as TidyPaws knows it: `chrome`, `brave`, `firefox`, `safari`…
    public var browserID: String
    /// The browser's name, as people know it.
    public var browser: String
    public var bundleID: String
    public var family: BrowserFamily
    /// The profile's name, as the browser shows it.
    public var profile: String
    /// The profile's folder.
    public var path: String
    /// Whether sync looks on. Deleting files doesn't sync, so history synced from the person's other devices can come
    /// back: the window says so, and points to the browser's own way of clearing it everywhere.
    public var syncsHistory: Bool

    public var id: String { path }

    public init(browserID: String, browser: String, bundleID: String, family: BrowserFamily, profile: String,
                path: String, syncsHistory: Bool) {
        self.browserID = browserID
        self.browser = browser
        self.bundleID = bundleID
        self.family = family
        self.profile = profile
        self.path = path
        self.syncsHistory = syncsHistory
    }
}

/// A browser Privacy knows where to look for, by folders in the home folder.
struct BrowserKind: Sendable {
    let id: String
    let name: String
    /// Its own first; then other editions that share its folders.
    let bundleIDs: [String]
    let family: BrowserFamily
    /// Chromium's user-data folder, Firefox's own folder, or Safari's.
    let folder: String
    /// Where macOS keeps its caches, with the profiles' folders inside it as in `folder`.
    let caches: String?

    static let safari = BrowserKind(id: "safari", name: "Safari", bundleIDs: ["com.apple.Safari"], family: .safari,
                                    folder: "Library/Safari", caches: "Library/Caches/com.apple.Safari")

    static let chromium: [BrowserKind] = [
        chromium("chrome", "Google Chrome", "com.google.Chrome", "Google/Chrome"),
        chromium("chrome-beta", "Google Chrome Beta", "com.google.Chrome.beta", "Google/Chrome Beta"),
        chromium("chrome-dev", "Google Chrome Dev", "com.google.Chrome.dev", "Google/Chrome Dev"),
        chromium("chrome-canary", "Google Chrome Canary", "com.google.Chrome.canary", "Google/Chrome Canary"),
        chromium("chromium", "Chromium", "org.chromium.Chromium", "Chromium"),
        chromium("brave", "Brave", "com.brave.Browser", "BraveSoftware/Brave-Browser"),
        chromium("edge", "Microsoft Edge", "com.microsoft.edgemac", "Microsoft Edge"),
        chromium("vivaldi", "Vivaldi", "com.vivaldi.Vivaldi", "Vivaldi"),
        // Opera keeps its first profile straight in its folder, and others in _side_profiles.
        chromium("opera", "Opera", "com.operasoftware.Opera", "com.operasoftware.Opera"),
        chromium("opera-gx", "Opera GX", "com.operasoftware.OperaGX", "com.operasoftware.OperaGX"),
        chromium("arc", "Arc", "company.thebrowser.Browser", "Arc/User Data"),
        chromium("dia", "Dia", "company.thebrowser.dia", "Dia/User Data"),
    ]

    /// Firefox's editions share one list of profiles, each locked by whichever has it open.
    static let firefox = BrowserKind(id: "firefox", name: "Firefox",
                                     bundleIDs: ["org.mozilla.firefox", "org.mozilla.firefoxdeveloperedition",
                                                 "org.mozilla.nightly"],
                                     family: .firefox, folder: "Library/Application Support/Firefox",
                                     caches: "Library/Caches/Firefox")

    static let all: [BrowserKind] = [safari] + chromium + [firefox]

    static func named(_ id: String) -> BrowserKind? { all.first { $0.id == id } }

    private static func chromium(_ id: String, _ name: String, _ bundleID: String, _ folder: String) -> BrowserKind {
        BrowserKind(id: id, name: name, bundleIDs: [bundleID], family: .chromium,
                    folder: "Library/Application Support/" + folder, caches: "Library/Caches/" + folder)
    }

    func profile(_ name: String, path: String, syncs: Bool) -> BrowserProfile {
        BrowserProfile(browserID: id, browser: self.name, bundleID: bundleIDs[0], family: family, profile: name,
                       path: path, syncsHistory: syncs)
    }
}

/// Finds browsers' profiles in a home folder, and whether each browser is open.
struct BrowserFinder: Sendable {
    let home: String
    let isRunning: @Sendable (String) -> Bool

    func profiles() -> [BrowserProfile] {
        BrowserKind.all.flatMap(profiles(of:))
    }

    func profiles(of kind: BrowserKind) -> [BrowserProfile] {
        switch kind.family {
        case .chromium: chromiumProfiles(kind)
        case .firefox: firefoxProfiles(kind)
        case .safari: safariProfiles(kind)
        }
    }

    func folder(of kind: BrowserKind) -> String { home + "/" + kind.folder }

    /// The browser's name when it's open, as far as can be told: macOS says it's running, or it has a profile locked.
    func blockedBy(_ profile: BrowserProfile) -> String? {
        guard let kind = BrowserKind.named(profile.browserID) else { return nil }
        if kind.bundleIDs.contains(where: isRunning) { return kind.name }
        switch kind.family {
        case .chromium where Self.singletonLockHeld(folder(of: kind) + "/SingletonLock"): return kind.name
        case .firefox where Self.firefoxLocked(profile.path): return kind.name
        default: return nil
        }
    }

    // MARK: Chromium

    /// The profiles in a Chromium browser's user-data folder: those `Local State` lists, with the names it gives them,
    /// and any other folder holding a `Preferences` file.
    func chromiumProfiles(_ kind: BrowserKind) -> [BrowserProfile] {
        let root = folder(of: kind)
        guard PrivacyDisk.isFolder(root) else { return [] }
        let names = Self.profileNames(PrivacyDisk.json(root + "/Local State") ?? [:])
        var folders = Set(names.keys.filter { PrivacyDisk.isPlainName($0) && PrivacyDisk.isFolder(root + "/" + $0) })
        for name in PrivacyDisk.names(in: root) where PrivacyDisk.isFile(root + "/" + name + "/Preferences") {
            folders.insert(name)
        }
        for name in PrivacyDisk.names(in: root + "/_side_profiles")
            where PrivacyDisk.isPlainName(name) && PrivacyDisk.isFile(root + "/_side_profiles/" + name + "/Preferences") {
            folders.insert("_side_profiles/" + name)
        }
        // Chromium's own, with nothing of the person's in them.
        folders.subtract(["System Profile", "Guest Profile"])
        var profiles: [BrowserProfile] = []
        if PrivacyDisk.isFile(root + "/Preferences") {
            profiles.append(kind.profile(names[""] ?? "Default", path: root,
                                         syncs: Self.chromiumSyncs(PrivacyDisk.json(root + "/Preferences") ?? [:])))
        }
        for name in Self.ordered(folders) {
            let path = root + "/" + name
            let preferences = PrivacyDisk.json(path + "/Preferences") ?? [:]
            let shown = names[name].flatMap { $0.isEmpty ? nil : $0 } ?? (name as NSString).lastPathComponent
            profiles.append(kind.profile(shown, path: path, syncs: Self.chromiumSyncs(preferences)))
        }
        return profiles
    }

    /// `Default` first, then `Profile 1`, `Profile 2`… in number order.
    static func ordered(_ folders: Set<String>) -> [String] {
        folders.sorted { a, b in
            if (a == "Default") != (b == "Default") { return a == "Default" }
            return a.compare(b, options: .numeric) == .orderedAscending
        }
    }

    /// Each profile's folder and its name, from `Local State`'s `profile.info_cache`.
    static func profileNames(_ localState: [String: Any]) -> [String: String] {
        guard let profile = localState["profile"] as? [String: Any],
              let cache = profile["info_cache"] as? [String: Any] else { return [:] }
        var names: [String: String] = [:]
        for (folder, info) in cache {
            names[folder] = (info as? [String: Any])?["name"] as? String ?? ""
        }
        return names
    }

    /// Whether a Chromium profile's `Preferences` say sync is on, or that someone is signed in to the browser, which
    /// can sync history too.
    static func chromiumSyncs(_ preferences: [String: Any]) -> Bool {
        if let sync = preferences["sync"] as? [String: Any], sync["has_setup_completed"] as? Bool == true { return true }
        if let accounts = preferences["account_info"] as? [[String: Any]],
           accounts.contains(where: { account in
               ["email", "gaia"].contains { !((account[$0] as? String) ?? "").isEmpty }
           }) {
            return true
        }
        // Brave's own sync keeps the seed of its sync chain here once it's set up.
        let brave = (preferences["brave"] as? [String: Any])?["sync"] as? [String: Any]
        if let seed = (brave?["v2"] as? [String: Any])?["seed"] as? String, !seed.isEmpty { return true }
        return false
    }

    /// Chromium holds `SingletonLock`, a link naming its computer and process (`MacBook.local-4242`), while it's
    /// open. One whose process has gone was left by a crash, and doesn't count; one that can't be read does.
    static func singletonLockHeld(_ path: String) -> Bool {
        guard let item = Walker.Item.at(path) else { return false }
        guard item.kind == .link, let target = try? FileManager.default.destinationOfSymbolicLink(atPath: path),
              let dash = target.lastIndex(of: "-"), let pid = Int32(target[target.index(after: dash)...]) else {
            return true
        }
        return PrivacyDisk.isAlive(pid)
    }

    // MARK: Firefox

    /// Firefox's profiles, from `profiles.ini` and `installs.ini`: only folders that are there, in the home folder.
    func firefoxProfiles(_ kind: BrowserKind) -> [BrowserProfile] {
        let root = folder(of: kind)
        guard PrivacyDisk.isFolder(root) else { return [] }
        var found: [(name: String, path: String)] = []
        func add(_ name: String?, _ given: String?, relative: Bool) {
            guard let given, let path = resolve(given, relative: relative, in: root),
                  !found.contains(where: { $0.path == path }) else { return }
            found.append((name.flatMap { $0.isEmpty ? nil : $0 } ?? (path as NSString).lastPathComponent, path))
        }
        let profiles = Self.ini(PrivacyDisk.contents(root + "/profiles.ini"))
        for section in profiles where section.name.hasPrefix("Profile") {
            add(section.values["Name"], section.values["Path"], relative: section.values["IsRelative"] != "0")
        }
        let installs = profiles.filter { $0.name.hasPrefix("Install") }
            + Self.ini(PrivacyDisk.contents(root + "/installs.ini"))
        for section in installs {
            add(nil, section.values["Default"], relative: true)
        }
        return found.map { name, path in
            let prefs = PrivacyDisk.contents(path + "/prefs.js").map { String(decoding: $0, as: UTF8.self) } ?? ""
            return kind.profile(name, path: path, syncs: Self.firefoxSyncs(prefs))
        }
    }

    /// A profile's folder from what `profiles.ini` says: inside Firefox's folder, or another folder in the home
    /// folder; never a link, and never by a path that climbs out.
    func resolve(_ given: String, relative: Bool, in root: String) -> String? {
        let parts = given.split(separator: "/")
        guard !given.isEmpty, !parts.contains(where: { $0 == "." || $0 == ".." }), !given.contains("\0") else {
            return nil
        }
        let path = NeverTouch.canonical(relative && !given.hasPrefix("/") ? root + "/" + given : given)
        guard path.hasPrefix(home + "/"), NeverTouch.isPlain(path), PrivacyDisk.isFolder(path) else { return nil }
        return path
    }

    /// The sections of an INI file, each with its keys and values.
    static func ini(_ data: Data?) -> [(name: String, values: [String: String])] {
        guard let data else { return [] }
        var sections: [(name: String, values: [String: String])] = []
        for raw in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("["), line.hasSuffix("]") {
                sections.append((String(line.dropFirst().dropLast()), [:]))
            } else if let equals = line.firstIndex(of: "="), !sections.isEmpty, !line.hasPrefix(";"),
                      !line.hasPrefix("#") {
                let key = line[..<equals].trimmingCharacters(in: .whitespaces)
                sections[sections.count - 1].values[key] = line[line.index(after: equals)...]
                    .trimmingCharacters(in: .whitespaces)
            }
        }
        return sections
    }

    /// Whether `prefs.js` names a Firefox account to sync with: `user_pref("services.sync.username", "…");`.
    static func firefoxSyncs(_ prefs: String) -> Bool {
        let key = "\"services.sync.username\""
        for line in prefs.split(whereSeparator: \.isNewline) where line.contains(key) {
            guard let range = line.range(of: key) else { continue }
            let value = line[range.upperBound...].drop { $0 == "," || $0 == " " }
            guard value.hasPrefix("\"") else { continue }
            if !value.dropFirst().prefix(while: { $0 != "\"" }).isEmpty { return true }
        }
        return false
    }

    /// Firefox locks a profile while it has it open: with `.parentlock`, which stays after Firefox quits, so only a
    /// lock still held on it counts, or with a `lock` link naming its process, as `192.168.1.2:+4242`.
    static func firefoxLocked(_ profile: String) -> Bool {
        let link = profile + "/lock"
        if let item = Walker.Item.at(link) {
            guard item.kind == .link, let target = try? FileManager.default.destinationOfSymbolicLink(atPath: link),
                  let plus = target.lastIndex(of: "+"), let pid = Int32(target[target.index(after: plus)...]) else {
                return true
            }
            if PrivacyDisk.isAlive(pid) { return true }
        }
        let path = profile + "/.parentlock"
        guard PrivacyDisk.isFile(path) else { return false }
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return true }
        defer { close(descriptor) }
        var lock = flock()
        lock.l_type = Int16(F_WRLCK)
        lock.l_whence = Int16(SEEK_SET)
        guard fcntl(descriptor, F_GETLK, &lock) == 0 else { return true }
        return lock.l_type != Int16(F_UNLCK)
    }

    // MARK: Safari

    /// Safari, as one: its profiles share its folders, and each profile's website data is cleared with the rest.
    /// Safari keeps `CloudTabs.db` for iCloud Tabs, which are there only when Safari syncs with iCloud, and then its
    /// history syncs too.
    func safariProfiles(_ kind: BrowserKind) -> [BrowserProfile] {
        let folder = folder(of: kind)
        guard PrivacyDisk.isFolder(folder) || PrivacyDisk.isFolder(home + "/" + Self.safariContainer) else { return [] }
        return [kind.profile("Safari", path: folder, syncs: Walker.Item.at(folder + "/CloudTabs.db") != nil)]
    }

    static let safariContainer = "Library/Containers/com.apple.Safari/Data/Library"
}
