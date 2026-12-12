import Foundation
import Testing
@testable import TidyPawsKit

@Suite("What Privacy never touches")
struct PrivacyNeverTouchTests {
    let home = "/Users/pug"
    var never: PrivacyNeverTouch { PrivacyNeverTouch(home: home) }
    var chrome: String { home + "/Library/Application Support/Google/Chrome" }
    var firefox: String { home + "/Library/Application Support/Firefox/Profiles/abc.default" }

    @Test("Passwords, what's filled in, sync data and certificates, with their SQLite files")
    func secrets() {
        for name in ["Login Data", "Login Data-journal", "Login Data For Account", "Web Data-wal", "Sync Data",
                     "Account Web Data"] {
            #expect(never.reason(for: chrome + "/Default/" + name, within: chrome) != nil, "\(name)")
        }
        for name in ["logins.json", "key4.db", "formhistory.sqlite", "formhistory.sqlite-shm", "cert9.db",
                     "autofill-profiles.json"] {
            #expect(never.reason(for: firefox + "/" + name, within: firefox) != nil, "\(name)")
        }
        #expect(never.reason(for: home + "/Library/Safari/Form Values") == PrivacyNeverTouch.autofillReason)
        #expect(never.reason(for: home + "/Library/Keychains/login.keychain-db") == PrivacyNeverTouch.keychainReason)
    }

    @Test("Extensions' storage, anywhere below the browser's folder")
    func extensions() {
        for path in ["Default/Local Extension Settings/abc/000003.log", "Default/Sync Extension Settings/abc",
                     "Default/Extension State", "Default/IndexedDB/chrome-extension_abc_0.indexeddb.leveldb",
                     "Default/IndexedDB/chrome-extension_abc_0.indexeddb.leveldb/000003.log"] {
            #expect(never.reason(for: chrome + "/" + path, within: chrome) == PrivacyNeverTouch.extensionReason,
                    "\(path)")
        }
        #expect(never.reason(for: firefox + "/storage/default/moz-extension+++abc/idb/1.sqlite", within: firefox)
            == PrivacyNeverTouch.extensionReason)
        #expect(never.reason(for: firefox + "/browser-extension-data/x/storage.js", within: firefox) != nil)
    }

    @Test("Bookmarks, settings, open tabs and Finder's sidebar")
    func settings() {
        for name in ["Bookmarks", "Preferences", "Secure Preferences", "Local State"] {
            #expect(never.reason(for: chrome + "/Default/" + name, within: chrome) == PrivacyNeverTouch.settingsReason)
        }
        #expect(never.reason(for: home + "/Library/Safari/SafariTabs.db") == PrivacyNeverTouch.settingsReason)
        let lists = home + "/Library/Application Support/com.apple.sharedfilelist/com.apple.LSSharedFileList."
        for name in ["FavoriteItems.sfl3", "FavoriteVolumes.sfl2", "ProjectsItems.sfl3"] {
            #expect(never.reason(for: lists + name) == PrivacyNeverTouch.sidebarReason)
        }
        #expect(never.reason(for: lists + "RecentDocuments.sfl3") == nil)
    }

    @Test("Messages, mail, calls and macOS's other records")
    func records() {
        for path in ["Library/Messages/chat.db", "Library/Mail/V10/x", "Library/Biome/streams",
                     "Library/Application Support/Knowledge/knowledgeC.db",
                     "Library/Application Support/CallHistoryDB/CallHistory.storedata"] {
            #expect(never.reason(for: home + "/" + path) == PrivacyNeverTouch.recordsReason, "\(path)")
        }
    }

    @Test("Firefox's history and icons are cleared row by row, never deleted whole")
    func shared() {
        #expect(never.reason(for: firefox + "/places.sqlite", within: firefox) == PrivacyNeverTouch.sharedReason)
        #expect(never.reason(for: firefox + "/places.sqlite-wal", within: firefox) == PrivacyNeverTouch.sharedReason)
        #expect(never.reason(for: firefox + "/places.sqlite", within: firefox, whole: false) == nil)
        #expect(never.reason(for: firefox + "/favicons.sqlite", within: firefox, whole: false) == nil)
    }

    @Test("What Privacy clears is allowed, and a path that isn't plain isn't")
    func allowed() {
        for path in ["Default/History", "Default/History-wal", "Default/Cookies", "Default/Network/Cookies",
                     "Default/IndexedDB/https_example.com_0.indexeddb.leveldb", "Default/Sessions/Session_1",
                     "ShaderCache", "Default/GPUCache"] {
            #expect(never.reason(for: chrome + "/" + path, within: chrome) == nil, "\(path)")
        }
        // Only the name counts above the folder a category works in: macOS's download log is in Preferences.
        #expect(never.reason(for: home + "/Library/Preferences/com.apple.LaunchServices.QuarantineEventsV2",
                             within: home + "/Library/Preferences", whole: false) == nil)
        #expect(never.reason(for: chrome + "/Default/../Default/History", within: chrome) == NeverTouch.pathReason)
        #expect(never.reason(for: "Default/History") == NeverTouch.pathReason)
    }
}
