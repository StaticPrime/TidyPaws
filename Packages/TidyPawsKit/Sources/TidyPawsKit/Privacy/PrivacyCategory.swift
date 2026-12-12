import Foundation

// What Privacy removes, and what it leaves, is translated from BleachBit's CleanerML cleaners for Chromium, Firefox,
// Safari and macOS (https://www.bleachbit.org), by Andrew Ziem and BleachBit's contributors, which are free software
// under the GNU General Public License, version 3 or later. BleachBit's options that can lose what people keep are
// left out: sync data, passwords, form history, search engines, and deleting whole Sessions, IndexedDB or Local
// Storage folders, where extensions keep their data too.

/// The kinds of browser that keep their traces the same way, so each kind is cleaned the same way.
public enum BrowserFamily: String, Codable, Sendable, CaseIterable {
    /// Chrome and the browsers built on it: Chromium, Brave, Edge, Vivaldi, Opera, Arc and Dia.
    case chromium
    case firefox
    case safari
}

/// A program Privacy runs, and whether going on regardless is right when it fails.
public struct PrivacyCommand: Codable, Sendable, Equatable {
    public var command: ToolCommand
    /// Deleting a setting that isn't there fails, and so does stopping a program that isn't running: neither matters.
    public var mayFail: Bool

    public init(_ command: ToolCommand, mayFail: Bool = false) {
        self.command = command
        self.mayFail = mayFail
    }
}

/// One kind of trace Privacy clears: in each profile of a kind of browser, or in macOS. Each one names exactly the
/// files, rows or settings it takes, never "everything except…".
public enum PrivacyCategory: String, Codable, Sendable, CaseIterable, Identifiable {
    case safariHistory = "safari-history"
    case safariDownloads = "safari-downloads"
    case safariCookies = "safari-cookies"
    case safariCache = "safari-cache"
    case safariWebsiteData = "safari-website-data"
    case safariIcons = "safari-icons"
    case safariSavedState = "safari-saved-state"

    case chromiumHistory = "chromium-history"
    case chromiumDownloads = "chromium-downloads"
    case chromiumCookies = "chromium-cookies"
    case chromiumCache = "chromium-cache"
    case chromiumSiteData = "chromium-site-data"
    case chromiumLocalStorage = "chromium-local-storage"
    case chromiumLastSession = "chromium-last-session"
    case chromiumIcons = "chromium-icons"

    case firefoxHistory = "firefox-history"
    case firefoxDownloads = "firefox-downloads"
    case firefoxIcons = "firefox-icons"
    case firefoxCookies = "firefox-cookies"
    case firefoxCache = "firefox-cache"
    case firefoxSiteData = "firefox-site-data"
    case firefoxLastSession = "firefox-last-session"
    case firefoxPermissions = "firefox-permissions"

    case recentItems = "recent-items"
    case finderRecents = "finder-recents"
    case quickLookThumbnails = "quick-look-thumbnails"
    case downloadLog = "download-log"
    case shellHistory = "shell-history"
    case savedAppState = "saved-app-state"

    public var id: Self { self }

    /// How it's cleared.
    public enum Kind: String, Codable, Sendable {
        /// Whole files and folders are deleted.
        case files
        /// Rows are deleted from a database that holds more than this, so the rest of it stays.
        case rows
        /// macOS's own programs clear it.
        case command
        /// Files are emptied, not deleted, so what writes them carries on as before.
        case emptied
    }

    /// The browsers it's for; nil for macOS's own.
    public var family: BrowserFamily? {
        switch self {
        case .safariHistory, .safariDownloads, .safariCookies, .safariCache, .safariWebsiteData, .safariIcons,
             .safariSavedState:
            .safari
        case .chromiumHistory, .chromiumDownloads, .chromiumCookies, .chromiumCache, .chromiumSiteData,
             .chromiumLocalStorage, .chromiumLastSession, .chromiumIcons:
            .chromium
        case .firefoxHistory, .firefoxDownloads, .firefoxIcons, .firefoxCookies, .firefoxCache, .firefoxSiteData,
             .firefoxLastSession, .firefoxPermissions:
            .firefox
        case .recentItems, .finderRecents, .quickLookThumbnails, .downloadLog, .shellHistory, .savedAppState:
            nil
        }
    }

    public var kind: Kind {
        switch self {
        case .chromiumDownloads, .firefoxHistory, .firefoxDownloads, .firefoxIcons, .downloadLog: .rows
        case .finderRecents, .quickLookThumbnails: .command
        case .shellHistory: .emptied
        default: .files
        }
    }

    /// Never ticked to begin with: what it removes is often wanted, or shared with what's kept.
    public var isOptIn: Bool {
        switch self {
        case .chromiumLocalStorage, .firefoxPermissions, .safariSavedState, .shellHistory, .savedAppState: true
        default: false
        }
    }

    public var title: String {
        switch self {
        case .safariHistory, .chromiumHistory, .firefoxHistory: "History"
        case .safariDownloads, .chromiumDownloads, .firefoxDownloads: "Download History"
        case .safariCookies, .chromiumCookies, .firefoxCookies: "Cookies"
        case .safariCache, .chromiumCache, .firefoxCache: "Cache"
        case .safariWebsiteData: "Website Data"
        case .chromiumSiteData, .firefoxSiteData: "Site Data"
        case .chromiumLocalStorage: "Local & Session Storage"
        case .chromiumLastSession, .firefoxLastSession: "Last Session"
        case .safariIcons, .chromiumIcons, .firefoxIcons: "Website Icons"
        case .firefoxPermissions: "Site Permissions"
        case .safariSavedState: "Saved Windows"
        case .recentItems: "Recent Items"
        case .finderRecents: "Finder’s Recent Folders"
        case .quickLookThumbnails: "Quick Look Thumbnails"
        case .downloadLog: "Download Log"
        case .shellHistory: "Terminal History"
        case .savedAppState: "Saved App Windows"
        }
    }

    /// What it is and what clearing it does, in a sentence or two. Also the "What's this?" answer.
    public var description: String {
        switch self {
        case .safariHistory:
            "The pages you visited, the tabs you closed recently and your Top Sites. Open tabs, Tab Groups and "
                + "bookmarks stay."
        case .safariDownloads, .firefoxDownloads:
            "The list of files you downloaded. The files themselves stay where you saved them."
        case .chromiumDownloads:
            "The list of files you downloaded. The files themselves stay where you saved them. Clearing History "
                + "clears this too, as the browser keeps them together."
        case .safariCookies:
            "What websites keep to remember you, such as being signed in. You’ll be signed out of websites in Safari, "
                + "and in apps that share Safari’s cookies."
        case .chromiumCookies:
            "What websites keep to remember you, such as being signed in. You’ll be signed out of websites. The key "
                + "the browser keeps in your keychain stays."
        case .firefoxCookies:
            "What websites keep to remember you, such as being signed in. You’ll be signed out of websites."
        case .safariCache, .firefoxCache:
            "Copies of pages, pictures and scripts saved so websites open faster. The browser downloads them again "
                + "as you browse."
        case .chromiumCache:
            "Copies of pages, pictures and scripts saved so websites open faster, and the graphics the browser "
                + "prepared. The browser makes them again as you browse."
        case .safariWebsiteData:
            "What websites store in Safari to work offline or remember your settings, in every Safari profile. You "
                + "may be signed out of some websites."
        case .chromiumSiteData:
            "What websites store in the browser to work offline or remember your settings: their databases, offline "
                + "copies and files. What extensions store stays."
        case .firefoxSiteData:
            "What websites store in Firefox to work offline or remember your settings. What extensions store stays."
        case .chromiumLocalStorage:
            "Settings and data websites keep in the browser’s shared storage. Extensions keep theirs in the same "
                + "place, so clearing it can sign you out of an extension or lose what it kept."
        case .chromiumLastSession:
            "The windows and tabs the browser reopens when it starts. Sessions you saved yourself stay."
        case .firefoxLastSession:
            "The windows and tabs Firefox reopens when it starts, and its notes of which websites asked always to be "
                + "opened securely or from another address, which show where you’ve been."
        case .safariIcons, .chromiumIcons:
            "The small icons of websites you’ve visited, shown beside tabs, history and bookmarks. The browser "
                + "fetches them again."
        case .firefoxIcons:
            "The small icons of websites you’ve visited. Your bookmarks’ icons stay."
        case .chromiumHistory:
            "The pages you visited, the addresses suggested as you type, your most visited sites and which links "
                + "show as visited. Your bookmarks stay. The list of downloads goes too, as it’s kept with History."
        case .firefoxHistory:
            "The pages you visited, what you typed in the address bar and the list of downloads, taken out entry by "
                + "entry. Pages you bookmarked stay, without when you visited them."
        case .firefoxPermissions:
            "What you allowed or blocked for each website, such as the camera, your location or notifications. "
                + "Websites will ask again."
        case .safariSavedState:
            "How Safari’s windows were arranged, which macOS uses to reopen them as they were."
        case .recentItems:
            "The apps, documents and servers in the Apple menu’s Recent Items, and each app’s Open Recent list. The "
                + "files stay, and so do the places in Finder’s sidebar."
        case .finderRecents:
            "The folders in Finder’s Go ▸ Recent Folders, and the places you typed in Go to Folder. Finder restarts "
                + "to forget them."
        case .quickLookThumbnails:
            "Small previews of files you’ve looked at, which can show files you’ve since deleted. Your Mac makes them "
                + "again as you look at your files."
        case .downloadLog:
            "macOS’s record of each file you downloaded and where it came from. The files stay, and macOS still "
                + "checks each one the first time you open it."
        case .shellHistory:
            "The commands you typed in Terminal, which zsh and bash keep. Each file is emptied, not deleted. A "
                + "Terminal window that’s open writes what it remembers when it closes."
        case .savedAppState:
            "How each app’s windows were arranged, which macOS uses to reopen them as they were. Apps open with new "
                + "windows instead."
        }
    }

    public var symbol: String {
        switch self {
        case .safariHistory, .chromiumHistory, .firefoxHistory: "clock.arrow.circlepath"
        case .safariDownloads, .chromiumDownloads, .firefoxDownloads, .downloadLog: "arrow.down.circle"
        case .safariCookies, .chromiumCookies, .firefoxCookies: "birthday.cake"
        case .safariCache, .chromiumCache, .firefoxCache: "shippingbox"
        case .safariWebsiteData, .chromiumSiteData, .firefoxSiteData, .chromiumLocalStorage:
            "externaldrive.connected.to.line.below"
        case .chromiumLastSession, .firefoxLastSession: "rectangle.stack"
        case .safariIcons, .chromiumIcons, .firefoxIcons: "app.badge"
        case .firefoxPermissions: "hand.raised"
        case .safariSavedState, .savedAppState: "macwindow.on.rectangle"
        case .recentItems: "clock"
        case .finderRecents: "folder"
        case .quickLookThumbnails: "eye"
        case .shellHistory: "terminal"
        }
    }

    /// The categories for a kind of browser, or macOS's own for nil, in the order they're shown.
    public static func categories(for family: BrowserFamily?) -> [PrivacyCategory] {
        allCases.filter { $0.family == family }
    }

    // MARK: Commands

    /// What it runs once its files are gone, in order: fixed programs by full path with fixed arguments, so nothing
    /// else can be run in its name.
    public var commands: [PrivacyCommand] {
        switch self {
        case .recentItems:
            // The service that keeps the lists remembers them until it starts again.
            [PrivacyCommand(Self.killall("sharedfilelistd"), mayFail: true)]
        case .finderRecents:
            ["FXRecentFolders", "GoToField", "GoToFieldHistory"].map { key in
                PrivacyCommand(ToolCommand(program: "/usr/bin/defaults", arguments: ["delete", "com.apple.finder", key],
                                           timeout: 30),
                               mayFail: true)
            } + [PrivacyCommand(Self.killall("Finder"), mayFail: true)]
        case .quickLookThumbnails:
            [PrivacyCommand(ToolCommand(program: "/usr/bin/qlmanage", arguments: ["-r", "cache"], timeout: 60))]
        default:
            []
        }
    }

    private static func killall(_ name: String) -> ToolCommand {
        ToolCommand(program: "/usr/bin/killall", arguments: [name], timeout: 30)
    }
}
