import Foundation
import SQLite3
import Testing
@testable import TidyPawsKit

struct SQLiteTestError: Error, CustomStringConvertible {
    let description: String
}

/// Makes an SQLite database with SQLite's own C API. `keepWAL` leaves its `-wal` and `-shm` files beside it, as a
/// browser does while it's open.
func makeDatabase(_ path: String, _ sql: String, keepWAL: Bool = false) throws {
    try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                            withIntermediateDirectories: true)
    var database: OpaquePointer?
    guard sqlite3_open(path, &database) == SQLITE_OK else { throw SQLiteTestError(description: "Can’t open \(path)") }
    defer { sqlite3_close(database) }
    func run(_ sql: String) throws {
        var message: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(database, sql, nil, nil, &message) == SQLITE_OK else {
            let reason = message.map { String(cString: $0) } ?? "unknown"
            sqlite3_free(message)
            throw SQLiteTestError(description: reason)
        }
    }
    if keepWAL {
        try run("PRAGMA journal_mode = WAL")
        var on: Int32 = 1
        sqlite3_file_control(database, "main", SQLITE_FCNTL_PERSIST_WAL, &on)
    }
    try run(sql)
}

/// The first column of each row `sql` returns, as text, read with SQLite's own C API.
func column(_ path: String, _ sql: String) throws -> [String] {
    var database: OpaquePointer?
    guard sqlite3_open_v2(path, &database, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else {
        sqlite3_close(database)
        throw SQLiteTestError(description: "Can’t open \(path)")
    }
    defer { sqlite3_close(database) }
    var statement: OpaquePointer?
    guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK else {
        throw SQLiteTestError(description: String(cString: sqlite3_errmsg(database)))
    }
    defer { sqlite3_finalize(statement) }
    var found: [String] = []
    while sqlite3_step(statement) == SQLITE_ROW {
        found.append(sqlite3_column_text(statement, 0).map { String(cString: $0) } ?? "NULL")
    }
    return found
}

func count(_ path: String, _ table: String, _ condition: String = "") throws -> Int {
    Int(try column(path, "SELECT COUNT(*) FROM \(table)" + (condition.isEmpty ? "" : " WHERE " + condition)).first ?? "")
        ?? -1
}

/// Whether `text` is anywhere in a database's file or the `-wal`, `-journal` and `-shm` files beside it.
func lingers(_ text: String, in database: String) -> Bool {
    ([database] + ["-wal", "-journal", "-shm"].map { database + $0 }).contains { path in
        FileManager.default.contents(atPath: path)?.range(of: Data(text.utf8)) != nil
    }
}

/// Every file and link in a folder, with what's in it, to tell whether anything changed.
func snapshot(_ folder: String) -> [String: Data] {
    var found: [String: Data] = [:]
    Walker().walk(folder) { item in
        switch item.kind {
        case .file: found[item.path] = FileManager.default.contents(atPath: item.path) ?? Data()
        case .link: found[item.path] = Data(((try? FileManager.default.destinationOfSymbolicLink(atPath: item.path)) ?? "").utf8)
        default: break
        }
        return .goOn
    }
    return found
}

/// A pretend home with a Chrome of two profiles, a Firefox profile, Safari, and macOS's recent lists, download log
/// and Finder settings.
final class PrivacyHome {
    let fixture: Fixture
    var home: String { fixture.home }
    let chrome: String
    let personal: String
    let work: String
    let chromeCaches: String
    let firefox: String
    let firefoxCaches: String
    let safari: String
    let container: String
    let lists: String
    let quarantine: String
    /// Files that every clear-up leaves byte for byte.
    private(set) var kept: [String] = []

    init() throws {
        fixture = try Fixture()
        let home = fixture.home
        chrome = home + "/Library/Application Support/Google/Chrome"
        personal = chrome + "/Default"
        work = chrome + "/Profile 1"
        chromeCaches = home + "/Library/Caches/Google/Chrome"
        firefox = home + "/Library/Application Support/Firefox/Profiles/abcd1234.default-release"
        firefoxCaches = home + "/Library/Caches/Firefox/Profiles/abcd1234.default-release"
        safari = home + "/Library/Safari"
        container = home + "/Library/Containers/com.apple.Safari/Data/Library"
        lists = home + "/Library/Application Support/com.apple.sharedfilelist"
        quarantine = home + "/Library/Preferences/com.apple.LaunchServices.QuarantineEventsV2"
        try makeChrome()
        try makeFirefox()
        try makeSafari()
        try makeMacOS()
    }

    @discardableResult
    func text(_ path: String, _ text: String) throws -> String {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                withIntermediateDirectories: true)
        try Data(text.utf8).write(to: URL(fileURLWithPath: path))
        return path
    }

    private func keep(_ path: String) { kept.append(path) }

    private func makeChrome() throws {
        keep(try text(chrome + "/Local State",
                      #"{"profile": {"info_cache": {"Default": {"name": "Personal"}, "Profile 1": {"name": "Work"}}}}"#))
        keep(try text(personal + "/Preferences", #"{"sync": {"has_setup_completed": false}, "account_info": []}"#))
        keep(try text(work + "/Preferences", #"{"sync": {"has_setup_completed": true}}"#))
        keep(try text(personal + "/Bookmarks", #"{"roots": {"bookmark_bar": {"children": []}}}"#))
        try makeDatabase(personal + "/History", """
            CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT);
            CREATE TABLE visits (id INTEGER PRIMARY KEY, url INTEGER, visit_time INTEGER);
            CREATE TABLE downloads (id INTEGER PRIMARY KEY, target_path TEXT, tab_url TEXT);
            CREATE TABLE downloads_url_chains (id INTEGER, chain_index INTEGER, url TEXT);
            INSERT INTO urls VALUES (1, 'https://example.com/', 'Example'), (2, 'https://news.example/', 'News'),
                (3, 'https://shop.example/', 'Shop');
            INSERT INTO visits VALUES (1, 1, 100), (2, 1, 200), (3, 2, 300), (4, 3, 400), (5, 3, 500);
            INSERT INTO downloads VALUES (1, '/Users/pug/Downloads/a.dmg', 'https://example.com/'),
                (2, '/Users/pug/Downloads/b.zip', 'https://shop.example/');
            INSERT INTO downloads_url_chains VALUES (1, 0, 'https://example.com/a.dmg'), (2, 0, 'https://shop.example/b.zip');
            """, keepWAL: true)
        try makeDatabase(personal + "/Cookies", """
            CREATE TABLE cookies (host_key TEXT, name TEXT, value TEXT);
            INSERT INTO cookies VALUES ('example.com', 'a', '1'), ('example.com', 'b', '2'), ('news.example', 'c', '3'),
                ('shop.example', 'd', '4');
            """, keepWAL: true)
        try makeDatabase(work + "/History", """
            CREATE TABLE urls (id INTEGER PRIMARY KEY, url TEXT, title TEXT);
            CREATE TABLE visits (id INTEGER PRIMARY KEY, url INTEGER, visit_time INTEGER);
            CREATE TABLE downloads (id INTEGER PRIMARY KEY, target_path TEXT, tab_url TEXT);
            INSERT INTO urls VALUES (1, 'https://work.example/', 'Work');
            INSERT INTO visits VALUES (1, 1, 100);
            """)
        for name in ["Login Data", "Login Data-journal", "Web Data"] {
            keep(try fixture.file(personal + "/" + name, bytes: 2048))
        }
        keep(try fixture.file(personal + "/Local Extension Settings/abc/000003.log", bytes: 1024))
        keep(try fixture.file(personal + "/IndexedDB/chrome-extension_abc_0.indexeddb.leveldb/000003.log", bytes: 1024))
        try fixture.file(personal + "/IndexedDB/https_example.com_0.indexeddb.leveldb/000003.log", bytes: 8192)
        try fixture.file(personal + "/Sessions/Session_13300000000000000", bytes: 4096)
        try fixture.file(personal + "/Sessions/Tabs_13300000000000000", bytes: 4096)
        keep(try fixture.file(personal + "/Sessions/Saved Session", bytes: 4096))
        try fixture.file(personal + "/Local Storage/leveldb/000003.log", bytes: 4096)
        try fixture.file(personal + "/GPUCache/data_0", bytes: 8192)
        try fixture.file(chromeCaches + "/Default/Cache/Cache_Data/f_000001", bytes: 16384)
        try fixture.file(chrome + "/ShaderCache/data_1", bytes: 4096)
    }

    private func makeFirefox() throws {
        let firefoxFolder = home + "/Library/Application Support/Firefox"
        try text(firefoxFolder + "/profiles.ini", """
            [Profile0]
            Name=default-release
            IsRelative=1
            Path=Profiles/abcd1234.default-release
            Default=1

            [Profile1]
            Name=escape
            IsRelative=1
            Path=../../../Documents

            [General]
            StartWithLastProfile=1
            Version=2
            """)
        try text(firefoxFolder + "/installs.ini", "[2656FF1E876E9973]\nDefault=Profiles/abcd1234.default-release\nLocked=1\n")
        keep(try text(firefox + "/prefs.js", """
            // Mozilla User Preferences
            user_pref("browser.startup.page", 3);
            user_pref("services.sync.username", "pug@example.com");
            """))
        try makeDatabase(firefox + "/places.sqlite", """
            CREATE TABLE moz_places (id INTEGER PRIMARY KEY, url TEXT, title TEXT, visit_count INTEGER DEFAULT 0,
                last_visit_date INTEGER, frecency INTEGER DEFAULT -1, foreign_count INTEGER DEFAULT 0);
            CREATE TABLE moz_historyvisits (id INTEGER PRIMARY KEY, from_visit INTEGER, place_id INTEGER,
                visit_date INTEGER, visit_type INTEGER);
            CREATE TABLE moz_bookmarks (id INTEGER PRIMARY KEY, type INTEGER, fk INTEGER, parent INTEGER, title TEXT);
            CREATE TABLE moz_anno_attributes (id INTEGER PRIMARY KEY, name TEXT);
            CREATE TABLE moz_annos (id INTEGER PRIMARY KEY, place_id INTEGER, anno_attribute_id INTEGER, content TEXT);
            INSERT INTO moz_places VALUES (1, 'https://bookmarked.example/', 'Kept', 2, 200, 100, 1),
                (2, 'https://visited.example/', 'Visited', 3, 500, 50, 0),
                (3, 'https://files.example/app.dmg', 'app.dmg', 0, 600, 10, 0);
            INSERT INTO moz_historyvisits VALUES (1, 0, 1, 100, 1), (2, 0, 1, 200, 1), (3, 0, 2, 300, 1),
                (4, 0, 2, 400, 1), (5, 0, 2, 500, 1), (6, 0, 3, 600, 7);
            INSERT INTO moz_bookmarks VALUES (1, 2, NULL, 0, 'menu'), (2, 1, 1, 1, 'Kept');
            INSERT INTO moz_anno_attributes VALUES (1, 'downloads/destinationFileURI');
            INSERT INTO moz_annos VALUES (1, 3, 1, 'file:///Users/pug/Downloads/app.dmg');
            """, keepWAL: true)
        try makeDatabase(firefox + "/favicons.sqlite", """
            CREATE TABLE moz_icons (id INTEGER PRIMARY KEY, icon_url TEXT, root INTEGER DEFAULT 0, data BLOB);
            CREATE TABLE moz_pages_w_icons (id INTEGER PRIMARY KEY, page_url TEXT);
            CREATE TABLE moz_icons_to_pages (page_id INTEGER, icon_id INTEGER);
            INSERT INTO moz_icons VALUES (1, 'https://bookmarked.example/icon.png', 0, x'00'),
                (2, 'https://visited.example/icon.png', 0, x'00'), (3, 'https://bookmarked.example/favicon.ico', 1, x'00'),
                (4, 'https://visited.example/favicon.ico', 1, x'00');
            INSERT INTO moz_pages_w_icons VALUES (1, 'https://bookmarked.example/'), (2, 'https://visited.example/');
            INSERT INTO moz_icons_to_pages VALUES (1, 1), (2, 2);
            """)
        try makeDatabase(firefox + "/cookies.sqlite", """
            CREATE TABLE moz_cookies (id INTEGER PRIMARY KEY, host TEXT, name TEXT, value TEXT);
            INSERT INTO moz_cookies VALUES (1, 'example.com', 'a', '1'), (2, 'example.com', 'b', '2'),
                (3, 'visited.example', 'c', '3');
            """, keepWAL: true)
        try makeDatabase(firefox + "/permissions.sqlite", """
            CREATE TABLE moz_perms (id INTEGER PRIMARY KEY, origin TEXT, type TEXT, permission INTEGER);
            INSERT INTO moz_perms VALUES (1, 'https://example.com', 'camera', 1), (2, 'https://visited.example', 'geo', 2);
            """)
        for name in ["logins.json", "key4.db", "formhistory.sqlite", "cert9.db"] {
            keep(try fixture.file(firefox + "/" + name, bytes: 2048))
        }
        keep(try fixture.file(firefox + "/storage/default/moz-extension+++abc/idb/1.sqlite", bytes: 2048))
        try fixture.file(firefox + "/storage/default/https+++example.com/ls/data.sqlite", bytes: 4096)
        try fixture.file(firefox + "/sessionstore.jsonlz4", bytes: 4096)
        try fixture.file(firefox + "/sessionstore-backups/recovery.jsonlz4", bytes: 4096)
        keep(try fixture.file(firefox + "/sessionstore-backups/previous.jsonlz4", bytes: 4096))
        // Firefox leaves this behind when it quits: with no lock held on it, the profile isn't in use.
        try fixture.file(firefox + "/.parentlock", bytes: 0)
        try fixture.file(firefoxCaches + "/cache2/entries/0A1B2C", bytes: 8192)
    }

    private func makeSafari() throws {
        try makeDatabase(safari + "/History.db", """
            CREATE TABLE history_items (id INTEGER PRIMARY KEY, url TEXT);
            CREATE TABLE history_visits (id INTEGER PRIMARY KEY, history_item INTEGER, visit_time REAL);
            INSERT INTO history_items VALUES (1, 'https://example.com/'), (2, 'https://news.example/');
            INSERT INTO history_visits VALUES (1, 1, 1.0), (2, 1, 2.0), (3, 2, 3.0);
            """)
        let downloads = try PropertyListSerialization.data(
            fromPropertyList: ["DownloadHistory": [["DownloadEntryURL": "https://example.com/a.dmg"],
                                                   ["DownloadEntryURL": "https://example.com/b.zip"]]],
            format: .binary, options: 0)
        try downloads.write(to: URL(fileURLWithPath: safari + "/Downloads.plist"))
        try fixture.file(safari + "/RecentlyClosedTabs.plist", bytes: 1024)
        for name in ["SafariTabs.db", "Bookmarks.plist", "Form Values"] {
            keep(try fixture.file(safari + "/" + name, bytes: 2048))
        }
        try fixture.file(container + "/Cookies/Cookies.binarycookies", bytes: 4096)
        // Safari's from before its container, beside another app's, which signs that app in and stays.
        try fixture.file(home + "/Library/Cookies/Cookies.binarycookies", bytes: 4096)
        keep(try fixture.file(home + "/Library/Cookies/com.example.Mailer.binarycookies", bytes: 2048))
        try fixture.file(home + "/Library/Caches/com.apple.Safari/Cache.db", bytes: 8192)
    }

    private func makeMacOS() throws {
        for name in ["RecentDocuments.sfl3", "RecentApplications.sfl3", "RecentServers.sfl2"] {
            try fixture.file(lists + "/com.apple.LSSharedFileList." + name, bytes: 1024)
        }
        try fixture.file(lists + "/com.apple.LSSharedFileList.ApplicationRecentDocuments/com.apple.textedit.sfl3",
                         bytes: 1024)
        for name in ["FavoriteItems.sfl3", "FavoriteVolumes.sfl3", "ProjectsItems.sfl3"] {
            keep(try fixture.file(lists + "/com.apple.LSSharedFileList." + name, bytes: 1024))
        }
        let finder = try PropertyListSerialization.data(
            fromPropertyList: ["FXRecentFolders": [["name": "Projects"], ["name": "Taxes"]], "GoToField": "~/Projects",
                               "ShowPathbar": true],
            format: .binary, options: 0)
        try fixture.folder("Library/Preferences")
        try finder.write(to: URL(fileURLWithPath: home + "/Library/Preferences/com.apple.finder.plist"))
        try makeDatabase(quarantine, """
            CREATE TABLE LSQuarantineEvent (LSQuarantineEventIdentifier TEXT PRIMARY KEY, LSQuarantineAgentName TEXT,
                LSQuarantineDataURLString TEXT);
            INSERT INTO LSQuarantineEvent VALUES ('A', 'Safari', 'https://example.com/a.dmg'),
                ('B', 'Google Chrome', 'https://example.com/b.zip');
            """)
        try text(home + "/.zsh_history", ": 1700000000:0;ls\n: 1700000001:0;cd Projects\n")
        try fixture.file(home + "/Library/Saved Application State/com.apple.TextEdit.savedState/data.data", bytes: 2048)
        try fixture.file(home + "/Library/Saved Application State/com.apple.Safari.savedState/data.data", bytes: 2048)
    }

    func scanner(isRunning: @escaping @Sendable (String) -> Bool = { _ in false }) -> PrivacyScanner {
        PrivacyScanner(home: home, isRunning: isRunning)
    }

    func cleaner(_ runner: CommandRunner = ScriptedRunner().runner,
                 isRunning: @escaping @Sendable (String) -> Bool = { _ in false }) -> PrivacyCleaner {
        PrivacyCleaner(remover: fixture.remover(), runner: runner, isRunning: isRunning)
    }

    func snapshotOfKept() -> [String: Data] {
        Dictionary(uniqueKeysWithValues: kept.map { ($0, FileManager.default.contents(atPath: $0) ?? Data()) })
    }
}

extension Array where Element == PrivacyFind {
    func find(_ category: PrivacyCategory, _ profile: String? = nil) -> PrivacyFind? {
        first { $0.category == category && (profile == nil || $0.profile?.path == profile) }
    }
}

@Suite("Privacy: finding browsers and what they keep")
struct PrivacyScanTests {
    @Test("Each browser's profiles are found with the names the browser gives them, and whether sync is on")
    func profiles() throws {
        let place = try PrivacyHome()
        let profiles = place.scanner().browsers()
        #expect(profiles.map(\.browser) == ["Safari", "Google Chrome", "Google Chrome", "Firefox"])
        #expect(profiles.map(\.profile) == ["Safari", "Personal", "Work", "default-release"])
        #expect(profiles.map(\.path) == [place.safari, place.personal, place.work, place.firefox])
        #expect(profiles.map(\.syncsHistory) == [false, false, true, true])
        #expect(profiles.map(\.bundleID) == ["com.apple.Safari", "com.google.Chrome", "com.google.Chrome",
                                             "org.mozilla.firefox"])
        // profiles.ini's path that climbs out of Firefox's folder isn't taken for a profile.
        #expect(!profiles.contains { $0.path.hasSuffix("/Documents") })
    }

    @Test("A Chromium profile Local State doesn't list is found by its Preferences, and Opera's is its own folder")
    func profilesWithoutLocalState() throws {
        let place = try PrivacyHome()
        let brave = place.home + "/Library/Application Support/BraveSoftware/Brave-Browser"
        try place.text(brave + "/Default/Preferences", #"{"brave": {"sync": {"v2": {"seed": "c2VlZA=="}}}}"#)
        try place.text(brave + "/Profile 3/Preferences", "{}")
        try place.text(brave + "/System Profile/Preferences", "{}")
        try place.text(brave + "/Profile 12/Preferences", #"{"account_info": [{"email": "pug@example.com"}]}"#)
        let opera = place.home + "/Library/Application Support/com.operasoftware.Opera"
        try place.text(opera + "/Preferences", "{}")
        try place.text(opera + "/_side_profiles/a1b2/Preferences", "{}")
        let profiles = place.scanner().browsers()
        let braves = profiles.filter { $0.browserID == "brave" }
        #expect(braves.map(\.profile) == ["Default", "Profile 3", "Profile 12"])
        #expect(braves.map(\.syncsHistory) == [true, false, true])
        #expect(profiles.filter { $0.browserID == "opera" }.map(\.path) == [opera, opera + "/_side_profiles/a1b2"])
    }

    @Test("Sync is read from Chromium's Preferences and Firefox's prefs.js")
    func sync() {
        #expect(BrowserFinder.chromiumSyncs(["sync": ["has_setup_completed": true]]))
        #expect(BrowserFinder.chromiumSyncs(["account_info": [["email": "pug@example.com", "gaia": "123"]]]))
        #expect(!BrowserFinder.chromiumSyncs(["account_info": [["email": ""]], "sync": ["has_setup_completed": false]]))
        #expect(!BrowserFinder.chromiumSyncs([:]))
        #expect(BrowserFinder.firefoxSyncs(#"user_pref("services.sync.username", "pug@example.com");"#))
        #expect(!BrowserFinder.firefoxSyncs(#"user_pref("services.sync.username", "");"#))
        #expect(!BrowserFinder.firefoxSyncs(#"user_pref("services.sync.lastSync", "1700000000");"#))
    }

    @Test("Finds have the right sizes and counts, and scanning changes nothing")
    func finds() throws {
        let place = try PrivacyHome()
        let before = snapshot(place.home)
        let finds = place.scanner().scan()
        #expect(snapshot(place.home) == before)

        let history = try #require(finds.find(.chromiumHistory, place.personal))
        let databases = ["History", "History-wal", "History-shm"].map { place.personal + "/" + $0 }
        #expect(history.paths == databases)
        #expect(history.bytes == databases.compactMap { Walker.Item.at($0)?.allocated }.reduce(0, +))
        #expect(history.bytes > 0 && history.rows == 5 && history.files == 3)
        #expect(finds.find(.chromiumHistory, place.work)?.rows == 1)
        #expect(finds.find(.chromiumDownloads, place.personal)?.rows == 2)
        #expect(finds.find(.chromiumDownloads, place.personal)?.paths == [place.personal + "/History"])
        // Profile 1 has a downloads table with nothing in it.
        #expect(finds.find(.chromiumDownloads, place.work) == nil)
        #expect(finds.find(.chromiumCookies, place.personal)?.rows == 4)
        let cache = try #require(finds.find(.chromiumCache, place.personal))
        #expect(Set(cache.paths) == [place.personal + "/GPUCache", place.chromeCaches + "/Default/Cache",
                                     place.chrome + "/ShaderCache"])
        #expect(cache.bytes == 8192 + 16384 + 4096 && cache.files == 3)
        #expect(finds.find(.chromiumCache, place.work) == nil)
        #expect(finds.find(.chromiumSiteData, place.personal)?.paths
            == [place.personal + "/IndexedDB/https_example.com_0.indexeddb.leveldb"])
        #expect(finds.find(.chromiumLastSession, place.personal)?.paths
            == ["Session_13300000000000000", "Tabs_13300000000000000"].map { place.personal + "/Sessions/" + $0 })

        #expect(finds.find(.firefoxHistory)?.rows == 6)
        #expect(finds.find(.firefoxHistory)?.paths == [place.firefox + "/places.sqlite"])
        #expect(finds.find(.firefoxDownloads)?.rows == 1)
        #expect(finds.find(.firefoxIcons)?.rows == 1)
        #expect(finds.find(.firefoxCookies)?.rows == 3)
        #expect(finds.find(.firefoxPermissions)?.rows == 2)
        #expect(finds.find(.firefoxCache)?.paths == [place.firefoxCaches + "/cache2"])
        #expect(finds.find(.firefoxSiteData)?.paths == [place.firefox + "/storage/default/https+++example.com"])
        #expect(Set(finds.find(.firefoxLastSession)?.paths ?? [])
            == [place.firefox + "/sessionstore.jsonlz4", place.firefox + "/sessionstore-backups/recovery.jsonlz4"])

        #expect(finds.find(.safariHistory)?.rows == 3)
        #expect(finds.find(.safariDownloads)?.rows == 2)
        #expect(Set(finds.find(.safariCookies)?.paths ?? [])
            == [place.container + "/Cookies/Cookies.binarycookies", place.home + "/Library/Cookies/Cookies.binarycookies"])
        #expect(finds.find(.safariSavedState)?.paths
            == [place.home + "/Library/Saved Application State/com.apple.Safari.savedState"])

        #expect(Set(finds.find(.recentItems)?.paths ?? []) == Set(
            ["RecentDocuments.sfl3", "RecentApplications.sfl3", "RecentServers.sfl2"]
                .map { place.lists + "/com.apple.LSSharedFileList." + $0 }
                + [place.lists + "/com.apple.LSSharedFileList.ApplicationRecentDocuments/com.apple.textedit.sfl3"]))
        #expect(finds.find(.finderRecents)?.rows == 3)
        #expect(finds.find(.downloadLog)?.rows == 2)
        #expect(finds.find(.quickLookThumbnails) != nil)
        #expect(finds.find(.shellHistory)?.paths == [place.home + "/.zsh_history"])
        #expect(finds.find(.savedAppState)?.paths
            == [place.home + "/Library/Saved Application State/com.apple.TextEdit.savedState"])
    }

    @Test("Nothing that's never touched is among any find's paths, or inside one")
    func neverOffered() throws {
        let place = try PrivacyHome()
        let finds = place.scanner().scan()
        let never = PrivacyNeverTouch(home: place.home)
        #expect(finds.count > 20)
        for find in finds {
            for path in find.paths {
                #expect(never.reason(for: path, whole: find.category.kind != .rows) == nil, "\(path)")
                for kept in place.kept {
                    #expect(kept != path && !kept.hasPrefix(path + "/"), "\(kept) is in \(find.id)")
                }
            }
        }
        #expect(!finds.contains { $0.paths.contains { $0.hasSuffix("SafariTabs.db") || $0.contains("Saved Session") } })
    }

    @Test("Opt-in categories are never ticked to begin with, and the rest are")
    func optIn() throws {
        let place = try PrivacyHome()
        let finds = place.scanner().scan()
        #expect(Set(PrivacyCategory.allCases.filter(\.isOptIn))
            == [.chromiumLocalStorage, .firefoxPermissions, .safariSavedState, .shellHistory, .savedAppState])
        let optIns = finds.filter(\.category.isOptIn)
        #expect(Set(optIns.map(\.category)) == Set(PrivacyCategory.allCases.filter(\.isOptIn)))
        #expect(optIns.allSatisfy { !$0.selected })
        #expect(finds.filter { !$0.category.isOptIn }.allSatisfy { $0.selected })
        for category in PrivacyCategory.allCases {
            #expect(!category.title.isEmpty && category.description.count > 40 && !category.description.contains("'"))
        }
    }
}

@Suite("Privacy: clearing")
struct PrivacyCleanTests {
    @Test("Clearing everything takes history, cookies and the rest, and leaves what's kept byte for byte")
    func everything() throws {
        let place = try PrivacyHome()
        let finds = place.scanner().scan()
        let keptBefore = place.snapshotOfKept()
        let runner = ScriptedRunner()
        #expect(Walker.Item.at(place.personal + "/History-wal") != nil && Walker.Item.at(place.personal + "/History-shm") != nil)

        let outcome = place.cleaner(runner.runner).clean(finds)
        #expect(outcome.skipped.isEmpty, "\(outcome.skipped)")
        #expect(Set(outcome.cleared) == Set(finds.map(\.id)))
        #expect(place.snapshotOfKept() == keptBefore)

        // Chromium: History and Cookies go whole, with their -wal and -shm files.
        for name in ["History", "History-wal", "History-shm", "Cookies", "Cookies-wal", "Cookies-shm"] {
            #expect(Walker.Item.at(place.personal + "/" + name) == nil, "\(name)")
        }
        #expect(Walker.Item.at(place.work + "/History") == nil)
        #expect(Walker.Item.at(place.personal + "/IndexedDB/https_example.com_0.indexeddb.leveldb") == nil)
        #expect(Walker.Item.at(place.personal + "/Sessions/Session_13300000000000000") == nil)
        #expect(PrivacyDisk.isFolder(place.personal + "/GPUCache") && PrivacyDisk.names(in: place.personal + "/GPUCache").isEmpty)
        #expect(PrivacyDisk.names(in: place.personal + "/Local Storage").isEmpty)

        // Firefox: visits and unbookmarked places go row by row, and the bookmark stays.
        let places = place.firefox + "/places.sqlite"
        #expect(try count(places, "moz_historyvisits") == 0)
        #expect(try column(places, "SELECT url FROM moz_places") == ["https://bookmarked.example/"])
        #expect(try column(places, "SELECT visit_count || '/' || IFNULL(last_visit_date, 'none') FROM moz_places") == ["0/none"])
        #expect(try count(places, "moz_bookmarks") == 2)
        #expect(try count(places, "moz_annos") == 0)
        #expect(!lingers("visited.example", in: places) && !lingers("files.example", in: places))
        #expect(lingers("bookmarked.example", in: places))
        let favicons = place.firefox + "/favicons.sqlite"
        #expect(try column(favicons, "SELECT page_url FROM moz_pages_w_icons") == ["https://bookmarked.example/"])
        #expect(try column(favicons, "SELECT id FROM moz_icons ORDER BY id") == ["1", "3"])
        #expect(Walker.Item.at(place.firefox + "/cookies.sqlite") == nil && Walker.Item.at(place.firefox + "/cookies.sqlite-wal") == nil)
        #expect(Walker.Item.at(place.firefox + "/permissions.sqlite") == nil)
        #expect(Walker.Item.at(place.firefox + "/storage/default/https+++example.com") == nil)
        #expect(Walker.Item.at(place.firefox + "/sessionstore.jsonlz4") == nil)
        #expect(PrivacyDisk.names(in: place.firefoxCaches + "/cache2").isEmpty)

        // Safari, and macOS.
        #expect(Walker.Item.at(place.safari + "/History.db") == nil && Walker.Item.at(place.safari + "/Downloads.plist") == nil)
        #expect(Walker.Item.at(place.container + "/Cookies/Cookies.binarycookies") == nil)
        #expect(Walker.Item.at(place.home + "/Library/Cookies/Cookies.binarycookies") == nil)
        #expect(PrivacyDisk.names(in: place.lists) == ["com.apple.LSSharedFileList.ApplicationRecentDocuments"]
            + ["FavoriteItems.sfl3", "FavoriteVolumes.sfl3", "ProjectsItems.sfl3"].map { "com.apple.LSSharedFileList." + $0 })
        #expect(try count(place.quarantine, "LSQuarantineEvent") == 0 && !lingers("b.zip", in: place.quarantine))
        #expect(Walker.Item.at(place.home + "/.zsh_history")?.kind == .file)
        #expect(FileManager.default.contents(atPath: place.home + "/.zsh_history")?.isEmpty == true)
        #expect(Walker.Item.at(place.home + "/Library/Saved Application State/com.apple.TextEdit.savedState") == nil)

        // Visits in Firefox, its unbookmarked icon's page, and the two download events; Chromium's went with History.
        #expect(outcome.rowsRemoved == 6 + 1 + 2)
        #expect(outcome.emptiedFiles == 1 && outcome.removedFiles > 20 && outcome.freed > 0)
        #expect(runner.commands.map { [$0.program] + $0.arguments } == [
            ["/usr/bin/killall", "sharedfilelistd"],
            ["/usr/bin/defaults", "delete", "com.apple.finder", "FXRecentFolders"],
            ["/usr/bin/defaults", "delete", "com.apple.finder", "GoToField"],
            ["/usr/bin/defaults", "delete", "com.apple.finder", "GoToFieldHistory"],
            ["/usr/bin/killall", "Finder"],
            ["/usr/bin/qlmanage", "-r", "cache"],
        ])
        #expect(outcome.commands == runner.commands)
    }

    @Test("Chromium's download history goes on its own only while History stays")
    func chromiumDownloads() throws {
        let place = try PrivacyHome()
        let finds = place.scanner().scan()
        let history = place.personal + "/History"
        let alone = place.cleaner().clean([try #require(finds.find(.chromiumDownloads, place.personal))])
        #expect(alone.skipped.isEmpty && alone.rowsRemoved == 2)
        #expect(try count(history, "downloads") == 0 && count(history, "downloads_url_chains") == 0)
        #expect(try count(history, "visits") == 5 && count(history, "urls") == 3)
        // Written over and vacuumed away, not just unlisted.
        #expect(lingers("b.zip", in: history) == false && lingers("shop.example", in: history))

        let again = try PrivacyHome()
        let both = again.scanner().scan().filter { $0.profile?.path == again.personal }
            .filter { [.chromiumHistory, .chromiumDownloads].contains($0.category) }
        #expect(both.count == 2)
        let outcome = again.cleaner().clean(both)
        #expect(outcome.skipped.isEmpty && Set(outcome.cleared) == Set(both.map(\.id)))
        #expect(Walker.Item.at(again.personal + "/History") == nil && outcome.rowsRemoved == 0)
    }

    @Test("Firefox's download history goes on its own, leaving visits to other pages and bookmarks")
    func firefoxDownloads() throws {
        let place = try PrivacyHome()
        let find = try #require(place.scanner().scan().find(.firefoxDownloads))
        let outcome = place.cleaner().clean([find])
        #expect(outcome.skipped.isEmpty && outcome.rowsRemoved == 1)
        let places = place.firefox + "/places.sqlite"
        #expect(try count(places, "moz_historyvisits") == 5 && count(places, "moz_historyvisits", "visit_type = 7") == 0)
        #expect(try column(places, "SELECT url FROM moz_places ORDER BY id")
            == ["https://bookmarked.example/", "https://visited.example/"])
        #expect(try count(places, "moz_annos") == 0 && count(places, "moz_bookmarks") == 2)
    }

    @Test("A path added to a find, or one Privacy no longer offers, is left")
    func forged() throws {
        let place = try PrivacyHome()
        var find = try #require(place.scanner().scan().find(.chromiumCookies, place.personal))
        let loginData = place.personal + "/Login Data"
        let bookmarks = place.personal + "/Bookmarks"
        find.paths += [loginData, bookmarks, place.home + "/Documents"]
        let before = place.snapshotOfKept()
        let outcome = place.cleaner().clean([find])
        #expect(Set(outcome.skipped.map(\.path)) == [loginData, bookmarks, place.home + "/Documents"])
        #expect(outcome.skipped.allSatisfy { $0.reason == PrivacyCleaner.offeredReason || $0.reason == PrivacyCleaner.goneReason })
        #expect(place.snapshotOfKept() == before)
        #expect(Walker.Item.at(place.personal + "/Cookies") == nil)
    }
}

@Suite("Privacy: open browsers")
struct PrivacyOpenBrowserTests {
    @Test("A browser macOS says is open isn't ticked, and nothing of it changes when it's cleared")
    func openByBundleID() throws {
        let place = try PrivacyHome()
        let chromeIsOpen: @Sendable (String) -> Bool = { $0 == "com.google.Chrome" }
        let finds = place.scanner(isRunning: chromeIsOpen).scan()
        let chrome = finds.filter { $0.profile?.browserID == "chrome" }
        #expect(!chrome.isEmpty && chrome.allSatisfy { $0.blockedBy == "Google Chrome" && !$0.selected })
        #expect(finds.filter { $0.profile?.browserID == "firefox" }.allSatisfy { $0.blockedBy == nil })
        // Counted from the files as they are, without disturbing the open browser's.
        #expect(finds.find(.chromiumHistory, place.personal)?.rows == 5)

        let before = snapshot(place.chrome)
        let outcome = place.cleaner(isRunning: chromeIsOpen).clean(chrome)
        #expect(outcome.skipped.count == chrome.count)
        #expect(outcome.skipped.allSatisfy { $0.reason.contains("Google Chrome is open") })
        #expect(outcome.cleared.isEmpty && outcome.freed == 0)
        #expect(snapshot(place.chrome) == before)
    }

    @Test("A browser opened after the scan is left when it's cleared")
    func openedSinceTheScan() throws {
        let place = try PrivacyHome()
        let finds = place.scanner().scan().filter { $0.profile?.browserID == "firefox" }
        #expect(finds.count > 5 && finds.allSatisfy { $0.blockedBy == nil })
        let before = snapshot(place.firefox)
        let outcome = place.cleaner(isRunning: { $0 == "org.mozilla.firefox" }).clean(finds)
        #expect(outcome.skipped.count == finds.count && outcome.cleared.isEmpty)
        #expect(snapshot(place.firefox) == before)
    }

    @Test("Chromium's SingletonLock means it's open, unless the program that held it has gone")
    func singletonLock() throws {
        let place = try PrivacyHome()
        let lock = place.chrome + "/SingletonLock"
        try FileManager.default.createSymbolicLink(atPath: lock, withDestinationPath: "pug.local-\(getpid())")
        let finds = place.scanner().scan().filter { $0.profile?.browserID == "chrome" }
        #expect(!finds.isEmpty && finds.allSatisfy { $0.blockedBy == "Google Chrome" && !$0.selected })
        let before = snapshot(place.chrome)
        let outcome = place.cleaner().clean(finds)
        #expect(outcome.skipped.count == finds.count && snapshot(place.chrome) == before)

        try FileManager.default.removeItem(atPath: lock)
        try FileManager.default.createSymbolicLink(atPath: lock, withDestinationPath: "pug.local-99999999")
        #expect(place.scanner().scan().filter { $0.profile?.browserID == "chrome" }.allSatisfy { $0.blockedBy == nil })
    }

    @Test("Firefox's lock means its profile is open, but the .parentlock it leaves behind doesn't")
    func firefoxLock() throws {
        let place = try PrivacyHome()
        #expect(!BrowserFinder.firefoxLocked(place.firefox))
        try FileManager.default.createSymbolicLink(atPath: place.firefox + "/lock", withDestinationPath: "127.0.0.1:+\(getpid())")
        let finds = place.scanner().scan().filter { $0.profile?.browserID == "firefox" }
        #expect(!finds.isEmpty && finds.allSatisfy { $0.blockedBy == "Firefox" })
    }
}

@Suite("Privacy: macOS's commands")
struct PrivacyCommandTests {
    @Test("macOS's lists are cleared by fixed programs with fixed arguments")
    func fixed() {
        func shown(_ category: PrivacyCategory) -> [[String]] {
            category.commands.map { [$0.command.program] + $0.command.arguments }
        }
        #expect(shown(.recentItems) == [["/usr/bin/killall", "sharedfilelistd"]])
        #expect(shown(.finderRecents) == [["/usr/bin/defaults", "delete", "com.apple.finder", "FXRecentFolders"],
                                          ["/usr/bin/defaults", "delete", "com.apple.finder", "GoToField"],
                                          ["/usr/bin/defaults", "delete", "com.apple.finder", "GoToFieldHistory"],
                                          ["/usr/bin/killall", "Finder"]])
        #expect(shown(.quickLookThumbnails) == [["/usr/bin/qlmanage", "-r", "cache"]])
        #expect(PrivacyCategory.finderRecents.commands.allSatisfy { $0.mayFail })
        #expect(PrivacyCategory.quickLookThumbnails.commands.allSatisfy { !$0.mayFail })
        let others = PrivacyCategory.allCases.filter { ![.recentItems, .finderRecents, .quickLookThumbnails].contains($0) }
        #expect(others.allSatisfy { $0.commands.isEmpty })
        for step in PrivacyCategory.allCases.flatMap(\.commands) {
            #expect(step.command.program.hasPrefix("/usr/bin/") && step.command.timeout > 0)
        }
    }

    @Test("A setting that isn't there doesn't matter, but Quick Look failing is said")
    func failures() throws {
        let place = try PrivacyHome()
        let finds = place.scanner().scan().filter { [.finderRecents, .quickLookThumbnails].contains($0.category) }
        #expect(finds.count == 2)
        let runner = ScriptedRunner { command in
            CommandOutcome(status: 1, output: command.program == "/usr/bin/qlmanage" ? "Quick Look is busy.\n"
                : "Domain com.apple.finder does not exist\n")
        }
        let outcome = place.cleaner(runner.runner).clean(finds)
        #expect(runner.commands.count == 5)
        #expect(outcome.skipped.count == 1 && outcome.skipped[0].reason.contains("Quick Look is busy."))
        #expect(outcome.cleared == [finds.find(.finderRecents)?.id].compactMap { $0 })
    }
}
