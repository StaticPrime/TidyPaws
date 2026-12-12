import Foundation

/// What Privacy never removes from a browser or from macOS, whatever a category or a request says: passwords, what
/// the browser fills in, sync data, extensions' storage, bookmarks and settings, certificates and the keychain,
/// Finder's sidebar, and macOS's personal records. The cleaner checks every path against it before anything goes, on
/// top of TidyPaws' own never-touch list, which the Remover checks again.
public struct PrivacyNeverTouch: Sendable {
    public let home: String

    public init(home: String) {
        self.home = NeverTouch.canonical(home)
    }

    public static let passwordsReason = "It holds saved passwords, passkeys or certificates."
    public static let autofillReason = "It holds what the browser fills in for you, such as addresses and cards."
    public static let syncReason = "It holds the browser’s sync data, passkeys among it."
    public static let extensionReason = "It belongs to an extension, such as a password manager or a wallet."
    public static let settingsReason = "It holds your bookmarks, settings or open tabs."
    public static let keychainReason = "It’s part of your keychain."
    public static let sidebarReason = "It’s one of the lists in Finder’s sidebar."
    public static let recordsReason = "It holds your messages, mail, calls or other personal records."
    public static let sharedReason = "It also holds what Privacy keeps, so it’s only ever cleared entry by entry."

    /// Files and folders, by name: each also with the `-journal`, `-wal` and `-shm` files SQLite keeps beside it.
    static let names: [String: String] = {
        var names: [String: String] = [:]
        for name in ["Login Data", "Login Data For Account", "logins.json", "logins-backup.json", "key4.db", "key3.db",
                     "signons.sqlite", "cert9.db", "cert8.db", "pkcs11.txt", "cert_override.txt", "trusted_vault.pb"] {
            names[name] = passwordsReason
        }
        for name in ["Web Data", "Account Web Data", "autofill-profiles.json", "formhistory.sqlite", "Form Values"] {
            names[name] = autofillReason
        }
        for name in ["Sync Data", "Sync App Settings"] {
            names[name] = syncReason
        }
        for name in ["Local Extension Settings", "Sync Extension Settings", "Managed Extension Settings",
                     "Extension State", "Extension Rules", "Extension Scripts", "Extensions", "extensions",
                     "extensions.json", "extension-preferences.json", "extension-settings.json", "extension-store",
                     "extension-store-permissions", "browser-extension-data", "storage-sync-v2.sqlite",
                     "storage-sync.sqlite", "WebExtensions"] {
            names[name] = extensionReason
        }
        for name in ["Bookmarks", "Bookmarks.bak", "Preferences", "Secure Preferences", "Local State", "Bookmarks.plist",
                     "SafariTabs.db", "CloudTabs.db", "prefs.js", "user.js", "bookmarkbackups", "containers.json"] {
            names[name] = settingsReason
        }
        names["Keychains"] = keychainReason
        for name in ["knowledgeC.db", "chat.db", "CallHistory.storedata"] {
            names[name] = recordsReason
        }
        return names
    }()

    /// Names that start this way: what extensions keep among websites' data, and Finder's sidebar lists.
    static let prefixes: [(prefix: String, reason: String)] = [
        ("chrome-extension_", extensionReason), ("chrome-extension+++", extensionReason),
        ("moz-extension+++", extensionReason), ("safari-web-extension", extensionReason),
        ("com.apple.LSSharedFileList.FavoriteItems", sidebarReason),
        ("com.apple.LSSharedFileList.FavoriteVolumes", sidebarReason),
        ("com.apple.LSSharedFileList.ProjectsItems", sidebarReason),
        ("com.apple.LSSharedFileList.iCloudItems", sidebarReason),
    ]

    static let suffixes: [(suffix: String, reason: String)] = [(".keychain-db", keychainReason),
                                                               (".keychain", keychainReason)]

    /// Databases that hold what's kept beside what's cleared, so they're never deleted whole: Firefox's bookmarks are
    /// in its history, its bookmarks' icons among the rest, and macOS's download log is one table among others.
    static let sharedNames: Set<String> = ["places.sqlite", "favicons.sqlite",
                                           "com.apple.LaunchServices.QuarantineEventsV2"]

    /// Places in the home folder that hold personal records, with everything in them.
    static let places = ["Library/Messages", "Library/Mail", "Library/Containers/com.apple.mail", "Library/Biome",
                         "Library/Application Support/Knowledge", "Library/Application Support/CallHistoryDB",
                         "Library/Application Support/CallHistoryTransactions",
                         "Library/Application Support/com.apple.ScreenTimeAgent", "Library/Assistant",
                         "Library/Group Containers/group.com.apple.usernoted",
                         "Library/Application Support/NotificationCenter", "Library/Keychains"]

    /// Why `path` must stay, in words to show; nil when Privacy may clear it. Each part of the path below `root` (the
    /// folder the category works in, such as a browser's user-data folder) is checked, so nothing inside an extension's
    /// folder or a password database can be reached either; above `root` only the item's own name is. `whole` is for
    /// a path that's to be deleted, not have rows taken out of it.
    public func reason(for path: String, within root: String? = nil, whole: Bool = true) -> String? {
        guard NeverTouch.isPlain(path) else { return NeverTouch.pathReason }
        let path = NeverTouch.canonical(path)
        for place in Self.places {
            let full = home + "/" + place
            if path == full || path.hasPrefix(full + "/") {
                return place == "Library/Keychains" ? Self.keychainReason : Self.recordsReason
            }
        }
        let parts: [Substring]
        if let root = root.map(NeverTouch.canonical), path.hasPrefix(root + "/") {
            parts = path.dropFirst(root.count + 1).split(separator: "/")
        } else {
            parts = path.split(separator: "/").suffix(1)
        }
        for part in parts {
            if let reason = Self.reason(forName: String(part)) { return reason }
        }
        if whole, let name = parts.last.map(String.init), Self.sharedNames.contains(Self.withoutCompanion(name)) {
            return Self.sharedReason
        }
        return nil
    }

    /// Why something of this name must stay, if it must.
    static func reason(forName name: String) -> String? {
        let base = withoutCompanion(name)
        if let reason = names[base] { return reason }
        if let match = prefixes.first(where: { base.hasPrefix($0.prefix) }) { return match.reason }
        if let match = suffixes.first(where: { base.hasSuffix($0.suffix) }) { return match.reason }
        return nil
    }

    /// The database a `-journal`, `-wal` or `-shm` file belongs to.
    static func withoutCompanion(_ name: String) -> String {
        for suffix in PrivacyDisk.companions where name.hasSuffix(suffix) && name.count > suffix.count {
            return String(name.dropLast(suffix.count))
        }
        return name
    }

    /// The first thing inside `folder` that must stay, by its name, as a reason to leave the whole folder alone.
    func firstProtected(inside folder: String) -> String? {
        var found: String?
        Walker().walk(folder) { item in
            guard item.depth > 0 else { return .goOn }
            let name = (item.path as NSString).lastPathComponent
            if Self.reason(forName: name) != nil {
                found = item.path
                return .stop
            }
            return .goOn
        }
        return found
    }
}
