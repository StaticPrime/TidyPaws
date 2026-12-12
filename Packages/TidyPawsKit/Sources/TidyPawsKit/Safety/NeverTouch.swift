import Foundation

/// What TidyPaws never removes, whatever a rule or a person asks. The Helper checks it when a scan finds something and
/// again just before removing it, and the admin tool checks it on its own, so a mistaken rule, a bug or a forged request
/// can't get past it.
public struct NeverTouch: Sendable {
    public let home: String
    /// Folders that never go themselves, though what's in them may.
    private let folders: Set<String>
    /// Places that never go, with everything in them, and why.
    private let places: [(path: String, reason: String)]
    /// Single files that never go.
    private let files: Set<String>

    public static let systemReason = "It’s part of macOS."
    public static let folderReason = "It’s one of the folders your Mac is organised around, so TidyPaws only ever removes what’s in it."
    public static let secretsReason = "It holds passwords, keys or other credentials."
    public static let recordsReason = "It holds your mail, messages, contacts or other personal records."
    public static let puggleReason = "It belongs to a PuggleSoft app, which removes its own files."
    public static let libraryReason = "It’s a Photos, Music or TV library, or inside one, which only that app should change."
    public static let dockerReason = "Docker keeps every image, container and volume in this disk. Clean them up in Docker, or with Developer Junk."
    public static let backupReason = "macOS keeps it for Time Machine, Spotlight or earlier versions of your documents."
    public static let pathReason = "It isn’t a plain, full path."

    /// `home`: the person's home folder. `appBundles`: TidyPaws itself, wherever it's installed. `extraFolders`: more
    /// folders that never go themselves, such as the person's temporary and cache folders.
    public init(home: String = NSHomeDirectory(), appBundles: [String] = [], extraFolders: [String] = []) {
        let home = Self.canonical(home)
        self.home = home
        let user = ["Desktop", "Documents", "Downloads", "Movies", "Music", "Pictures", "Public", "Applications", ".Trash",
                    ".config", ".cache", ".local", "Library",
                    "Library/Caches", "Library/Logs", "Library/Logs/DiagnosticReports", "Library/Application Support",
                    "Library/Preferences", "Library/Preferences/ByHost", "Library/Containers", "Library/Group Containers",
                    "Library/LaunchAgents", "Library/Mobile Documents", "Library/CloudStorage",
                    "Library/Saved Application State", "Library/HTTPStorages", "Library/WebKit", "Library/Cookies",
                    "Library/Developer", "Library/Fonts", "Library/Services", "Library/Application Scripts",
                    "Library/Internet Plug-Ins", "Library/PreferencePanes", "Library/Screen Savers", "Library/Audio"]
            .map { "\(home)/\($0)" }
        let system = ["/", "/Applications", "/Applications/Utilities", "/Library", "/Users", "/Users/Shared", "/Volumes",
                      "/private", "/private/var", "/private/tmp", "/private/etc", "/private/var/log", "/private/var/folders",
                      "/opt", "/opt/homebrew", "/usr/local", "/usr/local/bin", "/cores",
                      "/Library/Caches", "/Library/Logs", "/Library/Logs/DiagnosticReports", "/Library/LaunchAgents",
                      "/Library/LaunchDaemons", "/Library/PrivilegedHelperTools", "/Library/Application Support",
                      "/Library/Preferences", "/Library/Extensions", "/Library/Fonts", "/Library/Audio",
                      "/Library/Internet Plug-Ins", "/Library/PreferencePanes", "/Library/Screen Savers", "/Library/Receipts"]
        folders = Set([home] + user + system + extraFolders.map(Self.canonical))

        var places: [(String, String)] = []
        for path in ["/System", "/bin", "/sbin", "/usr", "/private/var/db", "/private/var/vm", "/private/var/protected",
                     "/private/var/root", "/private/var/audit", "/private/var/networkd", "/Library/Apple", "/Library/Keychains",
                     "/Library/Security", "/Library/Updates", "/Library/Application Support/com.apple.TCC",
                     "/Library/Application Support/Apple", "/Library/Apple/System"] {
            places.append((path, Self.systemReason))
        }
        places.append(("\(home)/Library/Containers/com.docker.docker/Data/vms", Self.dockerReason))
        for path in ["Library/Keychains", ".ssh", ".gnupg", ".aws", ".azure", ".kube", ".docker", ".config/gcloud",
                     ".config/gh", ".password-store", "Library/Application Support/com.apple.TCC", ".ollama/id_ed25519",
                     ".cache/huggingface/token", ".cache/huggingface/stored_tokens"] {
            places.append(("\(home)/\(path)", Self.secretsReason))
        }
        for path in ["Library/Mail", "Library/Messages", "Library/Accounts", "Library/Photos", "Library/Calendars",
                     "Library/Application Support/AddressBook", "Library/Application Support/CallHistoryDB",
                     "Library/Application Support/CallHistoryTransactions", "Library/Application Support/Knowledge",
                     "Library/Biome", "Library/Suggestions", "Library/IdentityServices", "Library/Sharing",
                     "Library/Group Containers/group.com.apple.notes", "Library/Containers/com.apple.Notes",
                     "Library/Group Containers/group.com.apple.reminders", "Library/Containers/com.apple.mail/Data/Library/Mail",
                     ".claude/projects", ".claude/file-history", ".codex/sessions"] {
            places.append(("\(home)/\(path)", Self.recordsReason))
        }
        for name in ["HealthyPaws", "TidyPaws", "GuardDog", "PMail", "PugglePhotos", "PuggleDB", "PuggleDocs", "PuggleSheets",
                     "PuggleSlides"] {
            places.append(("\(home)/Library/Application Support/\(name)", Self.puggleReason))
            places.append(("/Library/Application Support/\(name)", Self.puggleReason))
        }
        places.append(("/usr/local/bin/guarddog", Self.puggleReason))
        for bundle in appBundles where !bundle.isEmpty {
            places.append((Self.canonical(bundle), Self.puggleReason))
        }
        self.places = places
        files = Set([".netrc", ".npmrc", ".pypirc", ".git-credentials", ".claude.json", ".claude/.credentials.json",
                     ".codex/auth.json", ".gemini/oauth_creds.json", ".zsh_history", ".bash_history"]
            .map { "\(home)/\($0)" })
    }

    /// Why `path` must be left alone, in words to show; nil when it may be removed.
    public func reason(for path: String) -> String? {
        guard Self.isPlain(path) else { return Self.pathReason }
        let path = Self.canonical(path)
        if folders.contains(path) { return Self.folderReason }
        if files.contains(path) { return Self.secretsReason }
        // The most particular place decides: /usr/local holds what people install, though the rest of /usr is macOS's.
        let within = places.filter { path == $0.path || path.hasPrefix($0.path + "/") }
        if let place = within.max(by: { $0.path.count < $1.path.count }) {
            let isInstalled = place.path == "/usr" && (path == "/usr/local" || path.hasPrefix("/usr/local/"))
            if !isInstalled { return place.reason }
        }
        // Every home folder, and every drive.
        let parts = path.split(separator: "/")
        if parts.count == 2, parts[0] == "Users" || parts[0] == "Volumes" { return Self.folderReason }
        return nameReason(path)
    }

    /// Whether everything in `path` is off limits, not just the folder itself: no rule may reach in there.
    public func protectsEverything(in path: String) -> Bool {
        let path = Self.canonical(path)
        guard let reason = reason(for: path) else { return false }
        return reason != Self.folderReason
    }

    // MARK: By name, anywhere

    private static let systemNames: Set<String> = [
        ".DocumentRevisions-V100", ".Spotlight-V100", ".fseventsd", ".MobileBackups", "Backups.backupdb", ".timemachine",
        ".vol", ".PKInstallSandboxManager", ".PKInstallSandboxManager-SystemSoftware", ".TemporaryItems",
    ]
    private static let libraryKinds = [".photoslibrary", ".musiclibrary", ".tvlibrary", ".photolibrary", ".aplibrary"]
    /// Password managers and wallets, by a word in the names of their folders.
    private static let secretKeepers = [
        "1password", "agilebits", "bitwarden", "keepassxc", "dashlane", "enpass", "lastpass", "protonpass", "proton pass",
        "nordpass", "keepersecurity", "strongbox", "electrum", "exodus", "ledger live", "com.ledger", "walletwasabi", "trezor",
    ]

    private func nameReason(_ path: String) -> String? {
        let parts = path.split(separator: "/")
        for part in parts {
            if Self.systemNames.contains(String(part)) { return Self.backupReason }
            if part.hasPrefix("com.pugglesoft.") || part.hasPrefix("PNQZ3UU9R9.com.pugglesoft.") { return Self.puggleReason }
            let lower = part.lowercased()
            // The library and everything in it: offered whole, it would take every photo or song with it.
            if Self.libraryKinds.contains(where: lower.hasSuffix) { return Self.libraryReason }
            if Self.secretKeepers.contains(where: lower.contains) { return Self.secretsReason }
        }
        return nil
    }

    // MARK: Paths

    /// Absolute, with nothing like `.` or `..` that could lead somewhere else.
    static func isPlain(_ path: String) -> Bool {
        guard path.hasPrefix("/"), !path.contains("//"), !path.contains("\0") else { return false }
        return !path.split(separator: "/").contains { $0 == "." || $0 == ".." }
    }

    /// The one way of writing a path TidyPaws compares: the usual path of what's on the data volume, `/private/var` for
    /// `/var` (and the same for `/tmp` and `/etc`), and no slash on the end.
    public static func canonical(_ path: String) -> String {
        var path = Walker.usualPath(path)
        for link in ["/var", "/tmp", "/etc"] where path == link || path.hasPrefix(link + "/") {
            path = "/private" + path
        }
        return path
    }
}
