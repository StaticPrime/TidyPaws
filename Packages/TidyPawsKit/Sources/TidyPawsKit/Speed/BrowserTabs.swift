import Foundation

/// A browser whose tabs TidyPaws can list and close through the browser's own scripting: Chrome and the browsers that
/// share its dictionary, and Safari. Firefox has no dictionary for tabs, and Arc's and Opera's work differently, so
/// they're left out. Nothing is ever run inside a page.
public struct TabBrowser: Codable, Sendable, Equatable, Hashable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        /// Tabs have ids of their own, and a window says whether it's incognito, whose tabs are left alone.
        case chromium
        /// Tabs are known only by where they are in their window, and pinned tabs show in every window.
        case safari
    }

    public var bundleID: String
    public var name: String
    public var kind: Kind

    public var id: String { bundleID }

    public init(_ bundleID: String, _ name: String, _ kind: Kind) {
        self.bundleID = bundleID
        self.name = name
        self.kind = kind
    }

    public static let all: [TabBrowser] = [
        TabBrowser("com.apple.Safari", "Safari", .safari),
        TabBrowser("com.apple.SafariTechnologyPreview", "Safari Technology Preview", .safari),
        TabBrowser("com.google.Chrome", "Google Chrome", .chromium),
        TabBrowser("com.google.Chrome.beta", "Chrome Beta", .chromium),
        TabBrowser("com.google.Chrome.dev", "Chrome Dev", .chromium),
        TabBrowser("com.google.Chrome.canary", "Chrome Canary", .chromium),
        TabBrowser("org.chromium.Chromium", "Chromium", .chromium),
        TabBrowser("com.brave.Browser", "Brave", .chromium),
        TabBrowser("com.microsoft.edgemac", "Microsoft Edge", .chromium),
        TabBrowser("com.vivaldi.Vivaldi", "Vivaldi", .chromium),
    ]

    public static func named(_ bundleID: String) -> TabBrowser? { all.first { $0.bundleID == bundleID } }
}

/// One open tab, as its browser told of it.
public struct BrowserTab: Codable, Sendable, Equatable, Hashable, Identifiable {
    /// The browser's bundle ID.
    public var browser: String
    /// The window's id, and where it is, front to back from 1.
    public var window: String
    public var windowOrder: Int
    /// Chrome's id for the tab; Safari has none, so its place in the window.
    public var tab: String
    /// Where it is in its window, left to right from 1.
    public var index: Int
    /// The tab showing in its window.
    public var isActive: Bool
    public var url: String
    public var title: String

    public init(browser: String, window: String, windowOrder: Int, tab: String, index: Int, isActive: Bool, url: String,
                title: String) {
        self.browser = browser
        self.window = window
        self.windowOrder = windowOrder
        self.tab = tab
        self.index = index
        self.isActive = isActive
        self.url = url
        self.title = title
    }

    /// What closing it is told: the window, the tab and the address it showed. A tab is closed only while all three
    /// are still the same, so one that's gone somewhere else since is left.
    public var key: String { [window, tab, url].joined(separator: TabScript.field) }
    public var id: String { browser + TabScript.field + key }
}

/// The scripts that list a browser's tabs and close some, written in Apple event codes, with the browser named only
/// as the script runs: they need no browser's dictionary, so they can be checked without one, and a browser that isn't
/// open is never started, as each asks first whether it's running.
public enum TabScript {
    static let field = "\u{1F}"
    static let row = "\u{1E}"

    /// Lists every tab of every window but incognito ones: a row for each, its fields apart.
    public static func list(_ kind: TabBrowser.Kind) -> String {
        switch kind {
        case .chromium:
            """
            on run argv
                set target to item 1 of argv
                if application id target is not running then return ""
                set US to character id 31
                set RS to character id 30
                set rows to {}
                tell application id target
                    set order to 0
                    repeat with w in (every «class cwin»)
                        set order to order + 1
                        try
                            if («property mode» of w) is not "incognito" then
                                set wid to («property ID  » of w) as text
                                set shown to «property acTI» of w
                                set ids to «property ID  » of every «class CrTb» of w
                                set urls to «property URL » of every «class CrTb» of w
                                set names to «property pnam» of every «class CrTb» of w
                                repeat with k from 1 to count of ids
                                    set u to item k of urls
                                    if u is missing value then set u to ""
                                    set n to item k of names
                                    if n is missing value then set n to ""
                                    set flag to "0"
                                    if k = shown then set flag to "1"
                                    set end of rows to wid & US & order & US & ((item k of ids) as text) & US & k & US & flag & US & u & US & n
                                end repeat
                            end if
                        end try
                    end repeat
                end tell
                set AppleScript's text item delimiters to RS
                set out to rows as text
                set AppleScript's text item delimiters to ""
                return out
            end run
            """
        case .safari:
            """
            on run argv
                set target to item 1 of argv
                if application id target is not running then return ""
                set US to character id 31
                set RS to character id 30
                set rows to {}
                tell application id target
                    set order to 0
                    repeat with w in (every «class cwin»)
                        set order to order + 1
                        try
                            set wid to («property ID  » of w) as text
                            set shown to «property pidx» of «property cTab» of w
                            set urls to «property pURL» of every «class bTab» of w
                            set names to «property pnam» of every «class bTab» of w
                            repeat with k from 1 to count of urls
                                set u to item k of urls
                                if u is missing value then set u to ""
                                set n to item k of names
                                if n is missing value then set n to ""
                                set flag to "0"
                                if k = shown then set flag to "1"
                                set end of rows to wid & US & order & US & k & US & k & US & flag & US & u & US & n
                            end repeat
                        end try
                    end repeat
                end tell
                set AppleScript's text item delimiters to RS
                set out to rows as text
                set AppleScript's text item delimiters to ""
                return out
            end run
            """
        }
    }

    /// Closes the tabs whose keys follow the browser's bundle ID, from each window's last tab to its first, so those
    /// still to close stay where they were, and never the tab showing in a window. Says how many it closed.
    public static func close(_ kind: TabBrowser.Kind) -> String {
        switch kind {
        case .chromium:
            """
            on run argv
                set target to item 1 of argv
                if application id target is not running then return "0"
                set US to character id 31
                set wanted to rest of argv
                set closed to 0
                tell application id target
                    repeat with w in (every «class cwin»)
                        try
                            if («property mode» of w) is not "incognito" then
                                set wid to («property ID  » of w) as text
                                set shown to «property acTI» of w
                                set ids to «property ID  » of every «class CrTb» of w
                                set urls to «property URL » of every «class CrTb» of w
                                repeat with k from (count of ids) to 1 by -1
                                    if k is not shown then
                                        set u to item k of urls
                                        if u is missing value then set u to ""
                                        if wanted contains {wid & US & ((item k of ids) as text) & US & u} then
                                            close «class CrTb» k of w
                                            set closed to closed + 1
                                        end if
                                    end if
                                end repeat
                            end if
                        end try
                    end repeat
                end tell
                return closed as text
            end run
            """
        case .safari:
            """
            on run argv
                set target to item 1 of argv
                if application id target is not running then return "0"
                set US to character id 31
                set wanted to rest of argv
                set closed to 0
                tell application id target
                    repeat with w in (every «class cwin»)
                        try
                            set wid to («property ID  » of w) as text
                            set shown to «property pidx» of «property cTab» of w
                            set urls to «property pURL» of every «class bTab» of w
                            repeat with k from (count of urls) to 1 by -1
                                if k is not shown then
                                    set u to item k of urls
                                    if u is missing value then set u to ""
                                    if wanted contains {wid & US & k & US & u} then
                                        close «class bTab» k of w
                                        set closed to closed + 1
                                    end if
                                end if
                            end repeat
                        end try
                    end repeat
                end tell
                return closed as text
            end run
            """
        }
    }

    /// The tabs a list script told of.
    public static func parse(_ output: String, browser: String) -> [BrowserTab] {
        output.trimmingCharacters(in: .newlines).components(separatedBy: row).compactMap { line in
            let fields = line.components(separatedBy: field)
            guard fields.count >= 7, let order = Int(fields[1]), let index = Int(fields[3]) else { return nil }
            // A title can't hold the separator, but in case it does, the rest is the title.
            return BrowserTab(browser: browser, window: fields[0], windowOrder: order, tab: fields[2], index: index,
                              isActive: fields[4] == "1", url: fields[5],
                              title: fields[6...].joined(separator: field))
        }
    }

    /// How many tabs a close script said it closed.
    public static func closed(_ output: String) -> Int {
        Int(output.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0
    }

    /// Why a script failed, from what osascript said: macOS's refusal to let TidyPaws control the browser is its own.
    public static func isNotAllowed(_ message: String) -> Bool {
        message.contains("-1743") || message.localizedCaseInsensitiveContains("not authorized to send apple events")
    }
}

/// The same page open in more than one tab.
public struct DuplicateTabs: Sendable, Equatable, Identifiable {
    /// The page's address, as the tabs are compared.
    public var page: String
    /// Every tab showing it, the one to keep first.
    public var tabs: [BrowserTab]

    public var id: String { (tabs.first?.browser ?? "") + TabScript.field + page }
    /// The one to keep, which stays whatever's ticked.
    public var kept: BrowserTab? { tabs.first }
    /// The rest: those offered to close, never one showing in its window.
    public var extra: [BrowserTab] { tabs.dropFirst().filter { !$0.isActive } }

    /// A page's address as tabs are compared: only web pages and files, with the scheme and host in lower case,
    /// without a default port or what follows "#", and with "/" for an empty path. The query stays: it often makes
    /// another page.
    public static func page(_ url: String) -> String? {
        guard var parts = URLComponents(string: url), let scheme = parts.scheme?.lowercased(),
              ["http", "https", "file"].contains(scheme) else { return nil }
        parts.scheme = scheme
        parts.host = parts.host?.lowercased()
        if (scheme == "http" && parts.port == 80) || (scheme == "https" && parts.port == 443) { parts.port = nil }
        parts.fragment = nil
        if parts.path.isEmpty { parts.path = "/" }
        return parts.string
    }

    /// The pages open more than once in one browser's tabs. In Safari only within a window, since a pinned tab shows
    /// in every window and closing it in one closes it in all. The tab to keep comes first: one showing in its window,
    /// else the front window's leftmost. Tabs showing in their windows are never offered, so a page showing in two
    /// windows keeps both.
    public static func find(_ tabs: [BrowserTab], kind: TabBrowser.Kind) -> [DuplicateTabs] {
        var order: [String] = []
        var grouped: [String: (page: String, tabs: [BrowserTab])] = [:]
        for tab in tabs {
            guard let page = page(tab.url) else { continue }
            let key = kind == .safari ? tab.window + field + page : page
            if grouped[key] == nil { order.append(key) }
            grouped[key, default: (page, [])].tabs.append(tab)
        }
        return order.compactMap { key in
            guard let group = grouped[key], group.tabs.count > 1 else { return nil }
            let sorted = group.tabs.sorted { a, b in
                if a.isActive != b.isActive { return a.isActive }
                return (a.windowOrder, a.index) < (b.windowOrder, b.index)
            }
            let found = DuplicateTabs(page: group.page, tabs: sorted)
            return found.extra.isEmpty ? nil : found
        }
    }

    private static let field = TabScript.field
}
