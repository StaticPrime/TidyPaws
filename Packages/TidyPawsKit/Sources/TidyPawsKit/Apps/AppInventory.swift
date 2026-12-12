import Foundation

/// An app on the Mac, as Applications lists it.
public struct InstalledApp: Codable, Sendable, Equatable, Identifiable {
    /// Where it came from, which is also how it's best kept up to date.
    public enum Source: String, Codable, Sendable, CaseIterable {
        case appStore, homebrew, setapp, steam, other

        public var title: String {
            switch self {
            case .appStore: "App Store"
            case .homebrew: "Homebrew"
            case .setapp: "Setapp"
            case .steam: "Steam"
            case .other: "Elsewhere"
            }
        }
    }

    public var id: String { path }
    public var path: String
    public var bundleID: String
    public var name: String
    public var version: String?
    /// Who signed it: "Google LLC", "Apple". Nil for App Store apps, which the App Store signs itself.
    public var vendor: String?
    public var source: Source
    /// Its Homebrew cask, when Homebrew installed it.
    public var cask: String?
    /// When it was last opened; nil when macOS never recorded it.
    public var lastUsed: Date?
    /// It only has code for Intel Macs.
    public var isIntelOnly: Bool
    public var isRunning: Bool
    /// About what removing the app itself frees.
    public var appBytes: Int64
    /// The space the app itself takes, which is more than removing it frees when parts of it are shared with clones
    /// or kept by a snapshot.
    public var appSize: Int64
    /// The space its files elsewhere take, those TidyPaws would remove with it to begin with.
    public var filesBytes: Int64
    /// Why TidyPaws doesn't remove it, when it doesn't.
    public var refusal: String?

    public init(path: String, bundleID: String, name: String, version: String? = nil, vendor: String? = nil,
                source: Source = .other, cask: String? = nil, lastUsed: Date? = nil, isIntelOnly: Bool = false,
                isRunning: Bool = false, appBytes: Int64 = 0, appSize: Int64? = nil, filesBytes: Int64 = 0,
                refusal: String? = nil) {
        self.path = path
        self.bundleID = bundleID
        self.name = name
        self.version = version
        self.vendor = vendor
        self.source = source
        self.cask = cask
        self.lastUsed = lastUsed
        self.isIntelOnly = isIntelOnly
        self.isRunning = isRunning
        self.appBytes = appBytes
        self.appSize = max(appSize ?? appBytes, appBytes)
        self.filesBytes = filesBytes
        self.refusal = refusal
    }

    /// About what removing the app and its files frees.
    public var bytes: Int64 { appBytes + filesBytes }
    /// The space the app and its files take.
    public var size: Int64 { appSize + filesBytes }
    /// Removing it frees noticeably less than it takes.
    public var sharesSpace: Bool { appSize - appBytes > max(appSize / 10, 10_000_000) }

    /// How long without being opened makes an app unused.
    public static let unusedAfter: TimeInterval = 180 * 24 * 60 * 60

    /// Opened, but not for six months. An app macOS has no record of opening isn't counted: it may just be new.
    public func isUnused(now: Date = Date()) -> Bool {
        lastUsed.map { now.timeIntervalSince($0) > Self.unusedAfter } ?? false
    }
}

/// Every app Applications found, and when.
public struct AppInventory: Codable, Sendable, Equatable {
    public var apps: [InstalledApp]
    public var scannedAt: Date
    /// Folders TidyPaws couldn't look in.
    public var unreadable: [String]
    /// The scan was stopped before it was through.
    public var isPartial: Bool

    public init(apps: [InstalledApp] = [], scannedAt: Date = Date(), unreadable: [String] = [], isPartial: Bool = false) {
        self.apps = apps
        self.scannedAt = scannedAt
        self.unreadable = unreadable
        self.isPartial = isPartial
    }

    public var bytes: Int64 { apps.reduce(0) { $0 + $1.bytes } }
    public var size: Int64 { apps.reduce(0) { $0 + $1.size } }

    public func app(_ path: String) -> InstalledApp? { apps.first { $0.path == path } }
}

/// Finds the apps people install: in Applications (theirs and everyone's, and the folders in them, such as Setapp's),
/// and Steam's games. macOS's own apps, which it keeps on its sealed system volume, aren't among them.
public struct AppFinder: Sendable {
    public var environment: PathEnvironment
    /// Where macOS's folders for everyone are: "" on a Mac, somewhere else in tests.
    public var system: String

    public init(environment: PathEnvironment, system: String = "") {
        self.environment = environment
        self.system = system
    }

    /// The folders apps are looked for in, and how many folders deep.
    public var places: [(folder: String, depth: Int)] {
        [(system + "/Applications", 2), (environment.home + "/Applications", 2),
         (environment.home + "/Library/Application Support/Steam/steamapps/common", 2)]
    }

    /// Every app bundle in those folders, by its full path: never one inside another, through a link, or one macOS
    /// protects.
    public func bundles(unreadable: inout [String]) -> [String] {
        var found: [String] = []
        for (folder, depth) in places {
            look(in: folder, depth: depth, found: &found, unreadable: &unreadable)
        }
        return found
    }

    private func look(in folder: String, depth: Int, found: inout [String], unreadable: inout [String]) {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: folder)
        } catch {
            // A folder that isn't there has no apps in it; one that can't be read is said.
            if (error as NSError).code != NSFileReadNoSuchFileError { unreadable.append(folder) }
            return
        }
        for name in names.sorted() where !name.hasPrefix(".") {
            let path = folder + "/" + name
            guard let item = Walker.Item.at(path), item.kind == .folder, !item.isProtected else { continue }
            if name.hasSuffix(".app") {
                found.append(path)
            } else if depth > 1 {
                look(in: path, depth: depth - 1, found: &found, unreadable: &unreadable)
            }
        }
    }

    /// Where an app came from.
    public static func source(of path: String, cask: String?) -> InstalledApp.Source {
        if FileManager.default.fileExists(atPath: path + "/Contents/_MASReceipt/receipt") { return .appStore }
        if cask != nil { return .homebrew }
        if path.contains("/Setapp/") { return .setapp }
        if path.contains("/steamapps/common/") { return .steam }
        return .other
    }
}

/// What Homebrew installed as casks: each app's file name ("Visual Studio Code.app") and its cask.
public enum Caskroom {
    public static let prefixes = ["/opt/homebrew", "/usr/local"]

    public static func apps(prefixes: [String] = prefixes) -> [String: String] {
        var apps: [String: String] = [:]
        for prefix in prefixes {
            let room = prefix + "/Caskroom"
            for token in (try? FileManager.default.contentsOfDirectory(atPath: room)) ?? [] where !token.hasPrefix(".") {
                for name in appNames(cask: token, in: room + "/" + token) { apps[name] = token }
            }
        }
        return apps
    }

    /// The apps a cask installed, from the copy of the cask Homebrew keeps with it.
    static func appNames(cask token: String, in folder: String) -> [String] {
        let metadata = folder + "/.metadata"
        let fileManager = FileManager.default
        // `.metadata/<version>/<when>/Casks/<token>.json`, or `.rb` from older Homebrews: the newest.
        let versions = ((try? fileManager.contentsOfDirectory(atPath: metadata)) ?? []).filter { !$0.hasPrefix(".") }
        for version in versions.sorted(by: { $0.compare($1, options: .numeric) == .orderedDescending }) {
            let times = ((try? fileManager.contentsOfDirectory(atPath: metadata + "/" + version)) ?? []).sorted().reversed()
            for time in times {
                let casks = metadata + "/" + version + "/" + time + "/Casks/" + token
                if let data = fileManager.contents(atPath: casks + ".json") { return appNames(json: data) }
                if let data = fileManager.contents(atPath: casks + ".rb") { return appNames(ruby: String(decoding: data, as: UTF8.self)) }
            }
        }
        return []
    }

    /// From a cask's JSON: `"artifacts": [{"app": ["Name.app"]}]`, with a `target` beside it or after the name for one
    /// installed under another name.
    static func appNames(json data: Data) -> [String] {
        guard let cask = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let artifacts = cask["artifacts"] as? [[String: Any]] else { return [] }
        var names: [String] = []
        for artifact in artifacts {
            guard let app = artifact["app"] as? [Any], let source = app.first as? String else { continue }
            let target = (artifact["target"] as? String) ?? ((app.dropFirst().first as? [String: Any])?["target"] as? String)
            names.append(((target ?? source) as NSString).lastPathComponent)
        }
        return names
    }

    /// From a cask's Ruby: `app "Name.app"`, or `app "Name.app", target: "Other.app"`.
    static func appNames(ruby: String) -> [String] {
        var names: [String] = []
        for line in ruby.split(separator: "\n") {
            let words = line.trimmingCharacters(in: .whitespaces)
            guard words.hasPrefix("app ") else { continue }
            let quoted = words.split(separator: "\"", omittingEmptySubsequences: false)
            guard quoted.count >= 3 else { continue }
            let target = words.contains("target:") && quoted.count >= 5 ? String(quoted[3]) : String(quoted[1])
            names.append((target as NSString).lastPathComponent)
        }
        return names
    }
}
