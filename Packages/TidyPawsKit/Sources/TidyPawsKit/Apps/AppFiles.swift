import Foundation

/// The kinds of things an app keeps around the Mac, as the uninstaller groups them.
public enum AppFileKind: String, Codable, Sendable, CaseIterable {
    case app, supportFiles, containers, caches, preferences, logs, crashReports, loginItems, receipts

    public var title: String {
        switch self {
        case .app: "The App"
        case .supportFiles: "Support Files"
        case .containers: "Containers"
        case .caches: "Caches"
        case .preferences: "Preferences"
        case .logs: "Logs"
        case .crashReports: "Crash Reports"
        case .loginItems: "Login Items"
        case .receipts: "Installer Receipts"
        }
    }

    public var description: String {
        switch self {
        case .app: "The app itself."
        case .supportFiles: "What the app keeps for itself: its data, downloads, saved windows and website data."
        case .containers: "The folders macOS gives the app, and those it shares with its other parts, holding its data."
        case .caches: "Copies the app keeps to work faster, which it would make again."
        case .preferences: "The app’s settings."
        case .logs: "Records the app kept of what it did."
        case .crashReports: "Reports macOS wrote when the app crashed."
        case .loginItems: "What starts parts of the app when you log in or the Mac starts up, and the helpers they start."
        case .receipts: "macOS’s record that an installer put the app on this Mac. Once the app is gone, forgetting it lets that installer run afresh. It needs an administrator’s password, so it isn’t ticked to begin with."
        }
    }

    public var symbol: String {
        switch self {
        case .app: "app.fill"
        case .supportFiles: "folder.fill"
        case .containers: "shippingbox.fill"
        case .caches: "archivebox.fill"
        case .preferences: "slider.horizontal.3"
        case .logs: "doc.text.fill"
        case .crashReports: "exclamationmark.triangle.fill"
        case .loginItems: "power.circle.fill"
        case .receipts: "doc.text.magnifyingglass"
        }
    }
}

/// Something of an app's, and why TidyPaws thinks it is.
public struct AppFile: Sendable, Equatable {
    public enum Evidence: Int, Sendable, Comparable {
        /// It's named after one of the app's names, which another app could share: never ticked to begin with.
        case name
        /// Homebrew's cask for the app names it.
        case cask
        /// It's named after the app's bundle ID or app group, or it starts the app: its own.
        case identity

        public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
    }

    public var path: String
    public var kind: AppFileKind
    public var evidence: Evidence
    /// Ticked to begin with: found by identity, or by the app's cask when no other app's cask names it too.
    public var sure: Bool

    public init(path: String, kind: AppFileKind, evidence: Evidence, sure: Bool? = nil) {
        self.path = path
        self.kind = kind
        self.evidence = evidence
        self.sure = sure ?? (evidence != .name)
    }

    public var note: String? {
        switch evidence {
        case .identity: nil
        case .cask: sure ? "Homebrew’s list for the app names it." : "Homebrew’s lists name it for another app too."
        case .name: "It’s named like the app, but that’s all TidyPaws can tell."
        }
    }
}

/// What every installed app lays claim to: its bundle IDs, app groups, names and casks' paths. What another app also
/// claims stays with that app.
public struct AppClaims: Sendable {
    private var counts: [String: Int] = [:]

    public init() {}

    public mutating func add(_ app: AppBundle, signing: AppBundle.Signing, casks: [CaskBook.Cask]) {
        for key in Self.keys(app, signing: signing, casks: casks) { counts[key, default: 0] += 1 }
    }

    /// Whether some app besides `app` claims `key`.
    func othersClaim(_ key: String) -> Bool { (counts[key] ?? 0) > 1 }

    static func keys(_ app: AppBundle, signing: AppBundle.Signing, casks: [CaskBook.Cask]) -> Set<String> {
        var keys = Set(app.allIDs.map { "id:" + $0.lowercased() })
        keys.formUnion(signing.appGroups.map { "group:" + $0.lowercased() })
        keys.formUnion(AppFileFinder.nameVariants(app).map { "name:" + $0.lowercased() })
        keys.formUnion(casks.flatMap(\.paths).map { "path:" + $0 })
        return keys
    }
}

/// Finds what an app keeps around the Mac, from what it is, never just from what it's called: files and folders
/// named after its bundle ID and those of what it carries, its app groups' containers, launch jobs that start it or
/// are named after it, its crash reports, and what Homebrew's cask for it names. Folders named like the app are
/// offered too, unticked. What another installed app also claims is left out, as is anything on the never-touch list
/// or the Ignore List.
public struct AppFileFinder: Sendable {
    public var environment: PathEnvironment
    public var neverTouch: NeverTouch
    public var settings: TidySettings
    public var casks: CaskBook
    /// Where macOS's folders for everyone are: "" on a Mac, somewhere else in tests.
    public var system: String
    /// Where Homebrew may be.
    public var homebrew: [String]
    /// The receipts of the packages that installed the app at a path: none unless the Helper looks.
    public var receipts: @Sendable (String) -> [PackageReceipt] = { _ in [] }

    public init(environment: PathEnvironment, neverTouch: NeverTouch, settings: TidySettings = TidySettings(),
                casks: CaskBook = .bundled, system: String = "", homebrew: [String] = Caskroom.prefixes) {
        self.environment = environment
        self.neverTouch = neverTouch
        self.settings = settings
        self.casks = casks
        self.system = system
        self.homebrew = homebrew
    }

    /// Names too general to say anything about which app a folder is for.
    static let generic: Set<String> = ["apple", "google", "microsoft", "adobe", "mozilla", "jetbrains", "app",
                                        "application", "applications", "helper", "launcher", "updater", "update", "data",
                                        "user data", "cache", "caches", "logs", "default", "settings", "support", "mac",
                                        "macos", "electron", "chromium", "browser", "client", "desktop", "agent"]

    /// The names a folder for the app might have: its name, its file name, both without spaces or a version at the
    /// end, and the last part of its bundle ID.
    public static func nameVariants(_ app: AppBundle) -> [String] {
        var names: [String] = []
        func add(_ name: String) {
            let name = name.trimmingCharacters(in: .whitespaces)
            guard name.count >= 3, !generic.contains(name.lowercased()), !name.contains("/"),
                  !names.contains(where: { $0.caseInsensitiveCompare(name) == .orderedSame }) else { return }
            names.append(name)
        }
        for name in [app.name, app.fileName] {
            add(name)
            add(name.filter { $0.isLetter || $0.isNumber })
            // "Studio 3" and "Studio 2026" are Studio.
            let words = name.split(separator: " ")
            if words.count > 1, let last = words.last, last.allSatisfy({ $0.isNumber || $0 == "." }) {
                add(words.dropLast().joined(separator: " "))
            }
        }
        if let tail = app.bundleID.split(separator: ".").last { add(String(tail)) }
        return names
    }

    /// The app and everything of its that's found, each once, with nothing inside something else that's found.
    public func files(of app: AppBundle, signing: AppBundle.Signing, cask token: String? = nil,
                      claims: AppClaims = AppClaims()) -> [AppFile] {
        var found: [String: AppFile] = [:]
        func offer(_ path: String, _ kind: AppFileKind, _ evidence: AppFile.Evidence, sure: Bool? = nil) {
            let path = NeverTouch.canonical(path)
            guard path != app.path, !path.hasPrefix(app.path + "/"), accepts(path) else { return }
            let file = AppFile(path: path, kind: kind, evidence: evidence, sure: sure)
            if let known = found[path], known.evidence >= evidence { return }
            found[path] = file
        }
        if accepts(app.path) { found[app.path] = AppFile(path: app.path, kind: .app, evidence: .identity) }

        let library = environment.home + "/Library", everyone = system + "/Library"
        let ids = app.allIDs.filter { !claims.othersClaim("id:" + $0.lowercased()) }
        for id in ids where PathPattern.isPlainName(id) {
            for (folder, kind) in [(library + "/Application Support/", AppFileKind.supportFiles),
                                   (library + "/Application Scripts/", .supportFiles), (library + "/HTTPStorages/", .supportFiles),
                                   (library + "/WebKit/", .supportFiles), (everyone + "/Application Support/", .supportFiles),
                                   (library + "/Caches/", .caches), (environment.cache + "/", .caches),
                                   (environment.temporary + "/", .caches), (everyone + "/Caches/", .caches),
                                   (library + "/Containers/", .containers), (library + "/Logs/", .logs),
                                   (everyone + "/Logs/", .logs)] {
                let path = folder + id
                if kind == .containers, !Self.containerBelongs(path, to: id) { continue }
                offer(path, kind, .identity)
            }
            offer(library + "/Caches/" + id + ".ShipIt", .caches, .identity)
            offer(library + "/HTTPStorages/" + id + ".binarycookies", .supportFiles, .identity)
            offer(library + "/Cookies/" + id + ".binarycookies", .supportFiles, .identity)
            offer(library + "/Saved Application State/" + id + ".savedState", .supportFiles, .identity)
            offer(library + "/Preferences/" + id + ".plist", .preferences, .identity)
            offer(everyone + "/Preferences/" + id + ".plist", .preferences, .identity)
            for path in glob(library + "/Preferences/ByHost/" + id + ".*.plist") { offer(path, .preferences, .identity) }
        }
        for group in signing.appGroups where PathPattern.isPlainName(group) && !claims.othersClaim("group:" + group.lowercased()) {
            offer(library + "/Group Containers/" + group, .containers, .identity)
        }

        // Launch jobs: named after the app, or starting something inside it, and the helpers those start.
        let cask = casks.casks(forApp: app.fileName + ".app", token: token).first
        let labels = Set(cask?.jobs ?? [])
        for folder in [library + "/LaunchAgents", everyone + "/LaunchAgents", everyone + "/LaunchDaemons"] {
            for name in (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [] where name.hasSuffix(".plist") {
                let path = folder + "/" + name
                let job = Self.launchJob(path)
                let label = job?.label ?? String(name.dropLast(".plist".count))
                let named = ids.contains { label == $0 || label.hasPrefix($0 + ".") }
                let starts = job?.program.map { $0.hasPrefix(app.path + "/") } ?? false
                guard named || starts || labels.contains(label) else { continue }
                offer(path, .loginItems, named || starts ? .identity : .cask)
                if let program = job?.program, program.hasPrefix(everyone + "/PrivilegedHelperTools/") {
                    offer(program, .loginItems, named || starts ? .identity : .cask)
                }
            }
        }
        let helpers = everyone + "/PrivilegedHelperTools"
        for name in (try? FileManager.default.contentsOfDirectory(atPath: helpers)) ?? []
            where ids.contains(where: { name == $0 || name.hasPrefix($0 + ".") }) {
            offer(helpers + "/" + name, .loginItems, .identity)
        }

        // Crash reports, named after the program that crashed.
        if let program = app.executable, program.count >= 3, PathPattern.isPlainName(program) {
            for folder in [library + "/Logs/DiagnosticReports", everyone + "/Logs/DiagnosticReports"] {
                for pattern in ["-*.ips", "_*.crash", "_*.diag", "_*.hang", "-*.diag"] {
                    for path in glob(folder + "/" + program + pattern) { offer(path, .crashReports, .identity) }
                }
            }
        }

        // What Homebrew's cask for it names.
        if let cask {
            for pattern in cask.paths where CaskBook.usable(pattern) {
                let full = pattern.hasPrefix("~/") ? environment.home + pattern.dropFirst() : system + pattern
                let shared = claims.othersClaim("path:" + pattern)
                for path in glob(full) { offer(path, Self.kind(of: path, library: library, everyone: everyone), .cask, sure: !shared) }
            }
            // Homebrew's own record of installing it, when Homebrew is the person's.
            for prefix in homebrew {
                let record = system + prefix + "/Caskroom/" + cask.token
                if token == cask.token, DeveloperTools.isOwn(system + prefix), DeveloperTools.isOwn(record) {
                    offer(record, .supportFiles, .identity)
                }
            }
        }

        // Folders named like it: offered, but never ticked to begin with.
        for name in Self.nameVariants(app) where !claims.othersClaim("name:" + name.lowercased()) && PathPattern.isPlainName(name) {
            for folder in [library + "/Application Support/", library + "/Caches/", library + "/Logs/",
                           everyone + "/Application Support/", everyone + "/Logs/"] {
                offer(folder + name, Self.kind(of: folder + name, library: library, everyone: everyone), .name)
            }
        }

        // The receipts of packages that installed it, which only an administrator can forget: never ticked to begin
        // with, so uninstalling doesn't ask for a password unless the person chooses to.
        for receipt in receipts(app.path) {
            let path = PackageReceipts.paths(of: receipt.id)[0]
            found[path] = AppFile(path: path, kind: .receipts, evidence: .identity, sure: false)
        }

        // Each thing once: what's inside something else found goes with it.
        let paths = found.keys.sorted()
        var kept: [AppFile] = []
        var last: String?
        for path in paths {
            if let last, path.hasPrefix(last + "/") { continue }
            kept.append(found[path]!)
            last = path
        }
        return kept.sorted { ($0.kind.order, $0.path) < ($1.kind.order, $1.path) }
    }

    /// Whether TidyPaws may offer what's at `path`: it's there, it isn't a link or only in iCloud, macOS doesn't
    /// protect it, and it's on neither the never-touch list nor the Ignore List.
    func accepts(_ path: String) -> Bool {
        guard let item = Walker.Item.at(path), item.kind != .link, !item.isProtected, !item.isDataless else { return false }
        return neverTouch.reason(for: path) == nil && !settings.isIgnored(path)
    }

    func glob(_ pattern: String) -> [String] {
        var unreadable: [String] = []
        return PathPattern.expand(pattern, in: environment, unreadable: &unreadable)
    }

    /// What kind of thing a path is, from where it is.
    static func kind(of path: String, library: String, everyone: String) -> AppFileKind {
        for base in [library, everyone] {
            for (folder, kind) in [("/Caches/", AppFileKind.caches), ("/Preferences/", .preferences),
                                   ("/Containers/", .containers), ("/Group Containers/", .containers),
                                   ("/Logs/DiagnosticReports/", .crashReports), ("/Logs/", .logs),
                                   ("/LaunchAgents/", .loginItems), ("/LaunchDaemons/", .loginItems),
                                   ("/PrivilegedHelperTools/", .loginItems)] where path.hasPrefix(base + folder) {
                return kind
            }
        }
        return .supportFiles
    }

    /// Whether a container is the app's: macOS records whose each one is, and one recorded as another's isn't.
    static func containerBelongs(_ path: String, to id: String) -> Bool {
        let metadata = path + "/.com.apple.containermanagerd.metadata.plist"
        guard let data = FileManager.default.contents(atPath: metadata),
              let list = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let owner = list["MCMMetadataIdentifier"] as? String else { return true }
        return owner == id
    }

    /// A launch job's label and the program it starts, from its property list.
    static func launchJob(_ path: String) -> (label: String?, program: String?)? {
        guard let data = Rule.Condition.contents(of: path),
              let job = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] else {
            return nil
        }
        return (job["Label"] as? String, Rule.Condition.program(of: job))
    }
}

extension AppFileKind {
    var order: Int { Self.allCases.firstIndex(of: self) ?? 0 }
}
