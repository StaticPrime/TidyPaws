import Foundation

/// One cask in Homebrew's catalog, with only what the Updater uses: which version of an app Homebrew knows of, and
/// where to download it.
public struct CatalogCask: Codable, Sendable, Equatable {
    public var token: String
    /// What people call it ("Microsoft Visual Studio Code").
    public var name: String?
    /// Homebrew's one-line description of it.
    public var desc: String?
    public var homepage: URL?
    /// Homebrew's version, which can carry a build after a comma ("4.102.0,247973"), or be "latest" when the cask
    /// always downloads whatever is newest.
    public var version: String
    /// The download for Apple silicon on the newest macOS.
    public var url: URL?
    /// The download's SHA-256 in hex; nil when the cask says "no_check", as a cask whose download changes in place has
    /// nothing to check against.
    public var sha256: String?
    /// Whether the app updates itself, so Homebrew leaves it to do so.
    public var autoUpdates: Bool
    /// The apps it installs, by file name: "Visual Studio Code.app".
    public var apps: [String]
    /// The oldest macOS it runs on, when the cask says: "14".
    public var minimumSystemVersion: String?
    /// The bundle IDs it quits before it's changed: a way to tell apart casks that install apps with the same name.
    public var quits: [String]
    /// Other downloads for other Macs, by Homebrew's name for them: "arm64_sonoma" for Apple silicon on macOS 14,
    /// "sonoma" for an Intel Mac on it.
    public var variations: [String: Download]
    public var isDisabled: Bool

    public struct Download: Codable, Sendable, Equatable {
        public var url: URL?
        public var sha256: String?
        public var version: String?

        public init(url: URL? = nil, sha256: String? = nil, version: String? = nil) {
            self.url = url
            self.sha256 = sha256
            self.version = version
        }
    }

    public init(token: String, name: String? = nil, desc: String? = nil, homepage: URL? = nil, version: String,
                url: URL? = nil, sha256: String? = nil, autoUpdates: Bool = false, apps: [String] = [],
                minimumSystemVersion: String? = nil, quits: [String] = [], variations: [String: Download] = [:],
                isDisabled: Bool = false) {
        self.token = token
        self.name = name
        self.desc = desc
        self.homepage = homepage
        self.version = version
        self.url = url
        self.sha256 = sha256
        self.autoUpdates = autoUpdates
        self.apps = apps
        self.minimumSystemVersion = minimumSystemVersion
        self.quits = quits
        self.variations = variations
        self.isDisabled = isDisabled
    }

    /// Whether its version says which version it is: "latest" doesn't.
    public var hasVersion: Bool {
        let version = version.trimmingCharacters(in: .whitespaces).lowercased()
        return !version.isEmpty && version != "latest"
    }

    /// The version to compare with an app's `CFBundleShortVersionString`: the part before any comma, as what comes
    /// after it is a build number or a download's code.
    public static func comparableVersion(_ version: String) -> String {
        String(version.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
            .trimmingCharacters(in: .whitespaces)
    }

    /// The download for a Mac running macOS `system`: the cask's own for Apple silicon, unless it has one for this
    /// macOS; for an Intel Mac, only one it names for this macOS.
    public func download(system: String, isAppleSilicon: Bool) -> Download? {
        let main = Download(url: url, sha256: sha256, version: version)
        guard let codename = Self.codename(system: system) else { return isAppleSilicon ? main : nil }
        if isAppleSilicon { return variations["arm64_" + codename].map { merged($0, over: main) } ?? main }
        return variations[codename].map { merged($0, over: main) }
    }

    private func merged(_ variation: Download, over main: Download) -> Download {
        Download(url: variation.url ?? main.url, sha256: variation.url == nil ? main.sha256 : variation.sha256,
                 version: variation.version ?? main.version)
    }

    /// Homebrew's name for a version of macOS, by its major version.
    static func codename(system: String) -> String? {
        let major = system.split(separator: ".").first.map(String.init) ?? system
        return ["11": "big_sur", "12": "monterey", "13": "ventura", "14": "sonoma", "15": "sequoia", "26": "tahoe",
                "27": "golden_gate"][major]
    }
}

/// Homebrew's public list of casks, `formulae.brew.sh/api/cask.json`, indexed by the apps they install. The Updater
/// uses it for apps without a Sparkle feed: an app is matched by its file name, and its `CFBundleShortVersionString`
/// is compared with the cask's version, because the cask's `bundle_version` is almost always empty.
public struct CaskCatalog: Sendable {
    public static let url = URL(string: "https://formulae.brew.sh/api/cask.json")!

    public let casks: [CatalogCask]
    private let byApp: [String: [Int]]

    public init(casks: [CatalogCask]) {
        self.casks = casks
        var byApp: [String: [Int]] = [:]
        for (index, cask) in casks.enumerated() where !cask.isDisabled {
            for app in Set(cask.apps.map { $0.lowercased() }) { byApp[app, default: []].append(index) }
        }
        self.byApp = byApp
    }

    public static let empty = CaskCatalog(casks: [])

    /// The largest catalog TidyPaws reads. Homebrew's is about 20 MB once unpacked.
    public static let sizeLimit = 256 << 20

    public enum Problem: Error, Equatable, CustomStringConvertible {
        case unreadable
        case tooLarge

        public var description: String {
            switch self {
            case .unreadable: "Homebrew’s list of apps couldn’t be read."
            case .tooLarge: "Homebrew’s list of apps is too large to be one."
            }
        }
    }

    /// The catalog in `data`, Homebrew's JSON. A cask that can't be read is left out rather than losing the rest.
    public static func parse(_ data: Data) throws -> CaskCatalog {
        guard data.count <= sizeLimit else { throw Problem.tooLarge }
        do {
            let entries = try JSONDecoder().decode([Lenient<CaskEntry>].self, from: data)
            return CaskCatalog(casks: entries.compactMap { $0.value?.cask })
        } catch {
            throw Problem.unreadable
        }
    }

    /// The casks that install an app with this file name ("Slack.app").
    public func casks(forApp fileName: String) -> [CatalogCask] {
        (byApp[fileName.lowercased()] ?? []).map { casks[$0] }
    }

    /// The cask for an installed app, by its file name. When several install an app of that name (1Password's beta
    /// and nightly casks install 1Password.app too), the one Homebrew installed comes first, then one that quits the
    /// app's bundle ID, then one that isn't a variant (no "@" in its token).
    public func match(appFileName: String, bundleID: String? = nil, installedTokens: Set<String> = []) -> CatalogCask? {
        let found = casks(forApp: appFileName)
        if let installed = found.first(where: { installedTokens.contains($0.token) }) { return installed }
        if let bundleID, let quitting = found.first(where: { $0.quits.contains(bundleID) }) { return quitting }
        return found.first { !$0.token.contains("@") } ?? found.first
    }

    /// Where Homebrew lives on Apple silicon and on Intel Macs.
    public static let prefixes = ["/opt/homebrew", "/usr/local"]

    /// Whether Homebrew installed the cask `token`: it keeps a folder for it in its Caskroom.
    public static func isHomebrewInstalled(token: String, prefixes: [String] = prefixes) -> Bool {
        guard !token.isEmpty, !token.contains("/"), token != ".", token != ".." else { return false }
        return prefixes.contains { prefix in
            var isFolder: ObjCBool = false
            return FileManager.default.fileExists(atPath: prefix + "/Caskroom/" + token, isDirectory: &isFolder)
                && isFolder.boolValue
        }
    }

    /// The Homebrew whose Caskroom holds `token`, as the path of its `brew`.
    public static func brew(forToken token: String, prefixes: [String] = prefixes) -> String? {
        prefixes.first { isHomebrewInstalled(token: token, prefixes: [$0]) }.map { $0 + "/bin/brew" }
    }
}

/// A cask as Homebrew's JSON writes it, read leniently: only the fields the Updater uses, with each artifact read for
/// its apps alone.
struct CaskEntry: Decodable {
    var token: String
    var name: [String]?
    var desc: String?
    var homepage: String?
    var url: String?
    var version: String?
    var sha256: String?
    var autoUpdates: Bool?
    var disabled: Bool?
    var artifacts: [Lenient<Artifact>]?
    var dependsOn: DependsOn?
    var variations: [String: Lenient<Variation>]?

    enum Keys: String, CodingKey {
        case token, name, desc, homepage, url, version, sha256, disabled, artifacts, variations
        case autoUpdates = "auto_updates"
        case dependsOn = "depends_on"
    }

    /// Only the token must be there; any other field that isn't what's expected is taken as missing.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: Keys.self)
        token = try container.decode(String.self, forKey: .token)
        name = try? container.decode([String].self, forKey: .name)
        desc = try? container.decode(String.self, forKey: .desc)
        homepage = try? container.decode(String.self, forKey: .homepage)
        url = try? container.decode(String.self, forKey: .url)
        version = try? container.decode(String.self, forKey: .version)
        sha256 = try? container.decode(String.self, forKey: .sha256)
        autoUpdates = try? container.decode(Bool.self, forKey: .autoUpdates)
        disabled = try? container.decode(Bool.self, forKey: .disabled)
        artifacts = try? container.decode([Lenient<Artifact>].self, forKey: .artifacts)
        dependsOn = try? container.decode(DependsOn.self, forKey: .dependsOn)
        variations = try? container.decode([String: Lenient<Variation>].self, forKey: .variations)
    }

    /// `"depends_on": {"macos": {">=": ["14"]}}`.
    struct DependsOn: Decodable {
        var macos: [String: Lenient<[String]>]?

        enum Keys: String, CodingKey { case macos }

        init(from decoder: Decoder) throws {
            macos = try? decoder.container(keyedBy: Keys.self).decode([String: Lenient<[String]>].self, forKey: .macos)
        }
    }

    struct Variation: Decodable {
        var url: String?
        var sha256: String?
        var version: String?
    }

    /// An artifact: `{"app": ["Name.app"], "target": "/Applications/Name.app"}`, or with a renamed app,
    /// `{"app": ["Source.app", {"target": "Name.app"}]}`; and the bundle IDs an `uninstall` stanza quits.
    struct Artifact: Decodable {
        var apps: [String] = []
        var quits: [String] = []

        enum Keys: String, CodingKey { case app, target, uninstall }

        init(from decoder: Decoder) throws {
            guard let container = try? decoder.container(keyedBy: Keys.self) else { return }
            if let app = try? container.decode([Lenient<AppPart>].self, forKey: .app),
               let source = app.first?.value?.name {
                let nested = app.dropFirst().compactMap { $0.value?.target }.first
                let target = (try? container.decode(String.self, forKey: .target)) ?? nested
                let name = ((target ?? source) as NSString).lastPathComponent
                if name.lowercased().hasSuffix(".app") { apps.append(name) }
            }
            if let stanzas = try? container.decode([Lenient<Uninstall>].self, forKey: .uninstall) {
                quits = stanzas.flatMap { $0.value?.quit ?? [] }
            }
        }
    }

    /// One piece of an `app` artifact: the app's name, or `{"target": …}`.
    struct AppPart: Decodable {
        var name: String?
        var target: String?

        enum Keys: String, CodingKey { case target }

        init(from decoder: Decoder) throws {
            if let name = try? decoder.singleValueContainer().decode(String.self) {
                self.name = name
            } else {
                target = try? decoder.container(keyedBy: Keys.self).decode(String.self, forKey: .target)
            }
        }
    }

    /// An `uninstall` stanza's `quit`, which is one bundle ID or a list of them.
    struct Uninstall: Decodable {
        var quit: [String] = []

        enum Keys: String, CodingKey { case quit }

        init(from decoder: Decoder) throws {
            guard let container = try? decoder.container(keyedBy: Keys.self) else { return }
            if let one = try? container.decode(String.self, forKey: .quit) {
                quit = [one]
            } else if let many = try? container.decode([String].self, forKey: .quit) {
                quit = many
            }
        }
    }

    var cask: CatalogCask? {
        guard !token.isEmpty, let version, !version.isEmpty else { return nil }
        let checksum = sha256.flatMap { $0 == "no_check" || $0.isEmpty ? nil : $0.lowercased() }
        let minimum = dependsOn?.macos?[">="]?.value?.first.flatMap { $0.first?.isNumber == true ? $0 : nil }
        var downloads: [String: CatalogCask.Download] = [:]
        for (key, variation) in variations ?? [:] where !key.hasSuffix("_linux") {
            guard let variation = variation.value else { continue }
            downloads[key] = CatalogCask.Download(
                url: variation.url.flatMap(URL.init(string:)),
                sha256: variation.sha256.flatMap { $0 == "no_check" ? nil : $0.lowercased() },
                version: variation.version)
        }
        let artifacts = (artifacts ?? []).compactMap(\.value)
        var apps: [String] = []
        for app in artifacts.flatMap(\.apps) where !apps.contains(app) { apps.append(app) }
        return CatalogCask(token: token, name: name?.first, desc: desc, homepage: homepage.flatMap(URL.init(string:)),
                           version: version, url: url.flatMap(URL.init(string:)), sha256: checksum,
                           autoUpdates: autoUpdates ?? false, apps: apps, minimumSystemVersion: minimum,
                           quits: artifacts.flatMap(\.quits), variations: downloads, isDisabled: disabled ?? false)
    }
}

/// A value that's read if it can be, and is nil rather than an error when it can't, so one odd entry in a list
/// doesn't lose the whole list.
struct Lenient<Value: Decodable>: Decodable {
    var value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}
