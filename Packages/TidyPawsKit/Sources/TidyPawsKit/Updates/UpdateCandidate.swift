import Foundation

/// What an installed app's bundle says that the Updater needs: who it is, which version it is, and where it looks for
/// its own updates. Only read, never run.
public struct UpdatableApp: Codable, Sendable, Equatable {
    public var path: String
    public var bundleID: String
    /// Its file name, "Visual Studio Code.app", which is what Homebrew's casks name it by.
    public var fileName: String
    /// `CFBundleShortVersionString`, the version people see, which casks are compared with.
    public var shortVersion: String?
    /// `CFBundleVersion`, the build, which Sparkle feeds are compared with.
    public var bundleVersion: String?
    /// Its Sparkle feed, when it names one at an https address.
    public var feed: SparkleFeed?
    /// Whether it came from the App Store, which updates it.
    public var isFromAppStore: Bool

    public init(path: String, bundleID: String, fileName: String? = nil, shortVersion: String? = nil,
                bundleVersion: String? = nil, feed: SparkleFeed? = nil, isFromAppStore: Bool = false) {
        self.path = path
        self.bundleID = bundleID
        self.fileName = fileName ?? (path as NSString).lastPathComponent
        self.shortVersion = shortVersion
        self.bundleVersion = bundleVersion
        self.feed = feed
        self.isFromAppStore = isFromAppStore
    }

    /// The version to show people.
    public var displayVersion: String { shortVersion ?? bundleVersion ?? "" }

    /// The app at `path`, if it's an app bundle with a bundle ID.
    public static func read(_ path: String) -> UpdatableApp? {
        guard let info = infoDictionary(path), let id = info["CFBundleIdentifier"] as? String, !id.isEmpty else {
            return nil
        }
        func text(_ key: String) -> String? {
            let value = (info[key] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return value?.isEmpty == false ? value : nil
        }
        let receipt = path + "/Contents/_MASReceipt/receipt"
        return UpdatableApp(path: path, bundleID: id, shortVersion: text("CFBundleShortVersionString"),
                            bundleVersion: text("CFBundleVersion"), feed: SparkleFeed.read(info: info),
                            isFromAppStore: FileManager.default.fileExists(atPath: receipt))
    }

    static func infoDictionary(_ bundle: String) -> [String: Any]? {
        guard let data = FileManager.default.contents(atPath: bundle + "/Contents/Info.plist") else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
    }
}

/// What a download is checked against before anything in it is opened.
public enum DownloadCheck: Codable, Sendable, Equatable, Hashable {
    /// Sparkle's: an Ed25519 signature of the archive, in base64, checked with the app's own public key.
    case edDSA(signature: String, publicKey: String)
    /// Homebrew's: the archive's SHA-256, in hex.
    case sha256(String)
    /// Nothing to check the archive against, as with a cask whose download changes in place ("no_check"). The new
    /// app's code signature is still checked, as it always is.
    case codeSignatureOnly
    /// Nothing TidyPaws can check: a Sparkle release signed only with DSA, or not at all. It's left to the app.
    case unverifiable
}

/// An update the Updater can offer for one installed app, and everything needed to install it.
public struct UpdateCandidate: Codable, Sendable, Equatable, Identifiable {
    /// Where the update comes from, which decides how it's installed.
    public enum Source: Codable, Sendable, Equatable, Hashable {
        /// The app's own Sparkle feed.
        case sparkle(feed: URL)
        /// Homebrew's cask `token`.
        case cask(token: String)
        /// The App Store, which installs its own apps' updates: TidyPaws opens the app's page there, where Update is.
        case appStore
        /// An app Homebrew says updates itself: TidyPaws opens it, so it can.
        case updatesItself
    }

    public var id: String { appPath }
    public var appPath: String
    public var bundleID: String
    public var installedVersion: String
    /// The version on offer; nil when only the App Store knows it.
    public var availableVersion: String?
    /// The App Store's number for the app, from Apple's lookup, which its page in the App Store is found by.
    public var appStoreID: Int?
    public var source: Source
    /// The archive to download: an https address, or nil when there's nothing for TidyPaws to download.
    public var downloadURL: URL?
    /// The archive's size in bytes, when the feed says.
    public var expectedSize: Int64?
    public var check: DownloadCheck
    public var releaseNotes: ReleaseNotes?
    /// What the app is, in a line, from its cask.
    public var summary: String?
    /// Whether Homebrew installed the copy on this Mac, so Homebrew updates it with `brew upgrade --cask`.
    public var isHomebrewInstalled: Bool
    /// Whether the download holds an installer package rather than the app itself.
    public var installsPackage: Bool

    public init(appPath: String, bundleID: String, installedVersion: String, availableVersion: String?,
                source: Source, downloadURL: URL? = nil, expectedSize: Int64? = nil,
                check: DownloadCheck = .unverifiable, releaseNotes: ReleaseNotes? = nil, summary: String? = nil,
                isHomebrewInstalled: Bool = false, installsPackage: Bool = false, appStoreID: Int? = nil) {
        self.appPath = appPath
        self.bundleID = bundleID
        self.installedVersion = installedVersion
        self.availableVersion = availableVersion
        self.source = source
        self.downloadURL = downloadURL
        self.expectedSize = expectedSize
        self.check = check
        self.releaseNotes = releaseNotes
        self.summary = summary
        self.isHomebrewInstalled = isHomebrewInstalled
        self.installsPackage = installsPackage
        self.appStoreID = appStoreID
    }

    /// The app's page in the App Store, where its Update button is, or the App Store's Updates page when its number
    /// isn't known.
    public var appStorePage: URL {
        URL(string: appStoreID.map { "macappstore://apps.apple.com/app/id\($0)" } ?? "macappstore://showUpdatesPage")!
    }

    /// The app's name, from its file name.
    public var appName: String { ((appPath as NSString).lastPathComponent as NSString).deletingPathExtension }
}

/// Decides what the Updater offers for each installed app, from its Sparkle feed or Homebrew's catalog. Fetching them
/// is someone else's work, so this only compares.
public enum UpdateFinder {
    /// What to offer for `app`, given its feed (`appcast`, when it has one and it was fetched) and Homebrew's
    /// `catalog`. Nil when there's nothing newer, or nothing to compare with.
    ///
    /// App Store apps are left to the App Store. An app with a Sparkle feed is compared with that feed only, as its own
    /// updater would be. Other apps are matched to a cask by their file name.
    public static func candidate(for app: UpdatableApp, appcast: Appcast?, catalog: CaskCatalog?,
                                 system: String = UpdateFinder.systemVersion,
                                 isAppleSilicon: Bool = UpdateFinder.isAppleSilicon,
                                 caskPrefixes: [String] = CaskCatalog.prefixes) -> UpdateCandidate? {
        if app.isFromAppStore {
            return UpdateCandidate(appPath: app.path, bundleID: app.bundleID, installedVersion: app.displayVersion,
                                   availableVersion: nil, source: .appStore)
        }
        let homebrewToken = catalog.flatMap { homebrewToken(for: app, in: $0, prefixes: caskPrefixes) }
        if let feed = app.feed {
            guard let item = appcast?.newest(system: system, isAppleSilicon: isAppleSilicon) else { return nil }
            return candidate(for: app, item: item, feed: feed, isHomebrewInstalled: homebrewToken != nil)
        }
        guard let catalog, let cask = catalog.match(appFileName: app.fileName, bundleID: app.bundleID,
                                                    installedTokens: homebrewToken.map { [$0] } ?? []) else {
            return nil
        }
        return candidate(for: app, cask: cask, system: system, isAppleSilicon: isAppleSilicon,
                         isHomebrewInstalled: homebrewToken == cask.token)
    }

    /// What a Sparkle release offers `app`: nil unless its build is newer than the app's. The download is checked
    /// with the app's EdDSA key; a release or an app without one is left to the app.
    public static func candidate(for app: UpdatableApp, item: AppcastItem, feed: SparkleFeed,
                                 isHomebrewInstalled: Bool = false) -> UpdateCandidate? {
        guard let installed = app.bundleVersion ?? app.shortVersion,
              VersionOrder.isNewer(item.version, than: installed) else { return nil }
        let check: DownloadCheck
        if let key = feed.publicEDKey, let signature = item.edSignature {
            check = .edDSA(signature: signature, publicKey: key)
        } else {
            check = .unverifiable
        }
        let packaged = ["package", "interactive-package"].contains(item.installationType?.lowercased() ?? "")
        return UpdateCandidate(appPath: app.path, bundleID: app.bundleID, installedVersion: app.displayVersion,
                               availableVersion: item.displayVersion, source: .sparkle(feed: feed.url),
                               downloadURL: item.downloadURL.flatMap(httpsOnly), expectedSize: item.length,
                               check: check, releaseNotes: item.releaseNotes, isHomebrewInstalled: isHomebrewInstalled,
                               installsPackage: packaged)
    }

    /// What a cask offers `app`: nil unless the cask's version, up to any comma, is newer than the app's
    /// `CFBundleShortVersionString`, and it runs on this Mac. A cask that updates itself is offered as such, to open.
    public static func candidate(for app: UpdatableApp, cask: CatalogCask, system: String = UpdateFinder.systemVersion,
                                 isAppleSilicon: Bool = UpdateFinder.isAppleSilicon,
                                 isHomebrewInstalled: Bool = false) -> UpdateCandidate? {
        guard cask.hasVersion, let installed = app.shortVersion ?? app.bundleVersion,
              let download = cask.download(system: system, isAppleSilicon: isAppleSilicon) else { return nil }
        if let minimum = cask.minimumSystemVersion, VersionOrder.compare(system, minimum) == .orderedAscending {
            return nil
        }
        let available = CatalogCask.comparableVersion(download.version ?? cask.version)
        guard !available.isEmpty, available.lowercased() != "latest",
              VersionOrder.isNewer(available, than: installed) else { return nil }
        if cask.autoUpdates {
            return UpdateCandidate(appPath: app.path, bundleID: app.bundleID, installedVersion: app.displayVersion,
                                   availableVersion: available, source: .updatesItself, summary: cask.desc,
                                   isHomebrewInstalled: isHomebrewInstalled)
        }
        let url = download.url.flatMap(httpsOnly)
        return UpdateCandidate(appPath: app.path, bundleID: app.bundleID, installedVersion: app.displayVersion,
                               availableVersion: available, source: .cask(token: cask.token), downloadURL: url,
                               check: download.sha256.map { .sha256($0) } ?? .codeSignatureOnly, summary: cask.desc,
                               isHomebrewInstalled: isHomebrewInstalled,
                               installsPackage: url?.pathExtension.lowercased() == "pkg")
    }

    /// The cask Homebrew installed `app` with, among those that install an app of its file name.
    public static func homebrewToken(for app: UpdatableApp, in catalog: CaskCatalog,
                                     prefixes: [String] = CaskCatalog.prefixes) -> String? {
        let casks = catalog.casks(forApp: app.fileName)
        return casks.first { CaskCatalog.isHomebrewInstalled(token: $0.token, prefixes: prefixes) }?.token
    }

    /// Downloads come only from https addresses.
    static func httpsOnly(_ url: URL) -> URL? {
        url.scheme?.lowercased() == "https" && url.host?.isEmpty == false ? url : nil
    }

    /// The running macOS, as "27.2.0".
    public static var systemVersion: String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
    }

    /// Whether this Mac has Apple silicon, even when TidyPaws runs through Rosetta.
    public static var isAppleSilicon: Bool {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.optional.arm64", &value, &size, nil, 0) == 0 && value == 1
    }
}
