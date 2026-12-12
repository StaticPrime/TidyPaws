import Foundation

/// Where Homebrew's casks say their apps keep files: the paths their `zap` and `uninstall` stanzas name, and the
/// launch jobs they stop. TidyPaws ships a copy, made by `Tools/make-cask-rules.swift`, and never downloads it. It's
/// used for any app a cask installs, however that app was installed, alongside TidyPaws' own search.
public struct CaskBook: Sendable {
    public struct Cask: Codable, Sendable, Equatable {
        public var token: String
        /// The apps it installs, by file name: "Visual Studio Code.app".
        public var apps: [String]
        /// Paths starting with `~/` or `/`, whose last parts may hold `*`, `?` and `[…]`.
        public var paths: [String]
        /// Launch job labels.
        public var jobs: [String]

        public init(token: String, apps: [String], paths: [String] = [], jobs: [String] = []) {
            self.token = token
            self.apps = apps
            self.paths = paths
            self.jobs = jobs
        }
    }

    public let casks: [Cask]
    private let byApp: [String: [Int]]

    public init(casks: [Cask]) {
        self.casks = casks
        var byApp: [String: [Int]] = [:]
        for (index, cask) in casks.enumerated() {
            for app in cask.apps { byApp[app.lowercased(), default: []].append(index) }
        }
        self.byApp = byApp
    }

    public static let empty = CaskBook(casks: [])

    /// The copy TidyPaws ships with; empty if it can't be read, as the uninstaller's own search still works without it.
    public static let bundled: CaskBook = {
        struct File: Decodable { var casks: [Cask] }
        guard let url = Bundle.module.url(forResource: "Casks/casks", withExtension: "json"),
              let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(File.self, from: data) else {
            return .empty
        }
        return CaskBook(casks: file.casks)
    }()

    /// The casks that install an app with this file name ("Slack.app"), Homebrew's own one first when it's named.
    public func casks(forApp fileName: String, token: String? = nil) -> [Cask] {
        let found = (byApp[fileName.lowercased()] ?? []).map { casks[$0] }
        guard let token else { return found }
        return found.filter { $0.token == token } + found.filter { $0.token != token }
    }

    /// Whether a cask's path is one TidyPaws will use. Its last part must name something, not stand for everything in
    /// a folder (`*`, `*.plist`), and it mustn't be one of macOS's own (`com.apple.…`), which casks sometimes list
    /// for the records macOS keeps about an app.
    public static func usable(_ pattern: String) -> Bool {
        guard pattern.hasPrefix("~/") || pattern.hasPrefix("/"), !pattern.contains("/../"), !pattern.contains("/./")
        else { return false }
        let last = (pattern as NSString).lastPathComponent
        let fixed = last.filter { !"*?[]!".contains($0) }
        let wildcards = last.filter { "*?[".contains($0) }.count
        guard fixed.count >= 3, wildcards == 0 || fixed.replacingOccurrences(of: ".plist", with: "").count >= 4 else {
            return false
        }
        if last.hasPrefix("com.apple.") || last.hasPrefix("group.com.apple.") { return false }
        // Recent-document lists are macOS's own records, kept by it.
        return !pattern.contains("/com.apple.sharedfilelist/")
    }
}
