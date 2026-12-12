import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Privacy as a tool: its finds as results, and clearing them into Activity")
struct PrivacyResultsTests {
    @Test("Each profile is a group, named when its browser has more than one, then macOS, with an item for each find")
    func groups() throws {
        let place = try PrivacyHome()
        let finds = place.scanner().scan()
        let groups = PrivacyResults.groups(finds, home: place.home)
        #expect(groups.map(\.title) == ["Safari", "Google Chrome · Personal", "Google Chrome · Work", "Firefox", "macOS"])
        #expect(groups.map(\.id) == [place.safari, place.personal, place.work, place.firefox, PrivacyResults.macOSGroup])
        #expect(PrivacyResults.places(groups) == ["Safari", "Google Chrome", "Firefox", "macOS"])
        #expect(groups.flatMap(\.items).map(\.id) == finds.map(\.id))
        #expect(groups.allSatisfy { $0.removal == .delete && !$0.needsAdmin })

        // Sync is said only where it's on, with the browser's own way to clear it everywhere.
        let personal = try #require(groups.first { $0.id == place.personal })
        let work = try #require(groups.first { $0.id == place.work })
        let firefox = try #require(groups.first { $0.id == place.firefox })
        #expect(!personal.description.contains("syncs"))
        #expect(work.description.contains("“Work” profile") && work.description.contains("may come back"))
        #expect(firefox.description.contains("Clear Recent History"))

        // Items take the find's ticks, the browser's icon and what was counted.
        let history = try #require(finds.find(.chromiumHistory, place.personal))
        let item = try #require(personal.items.first { $0.id == history.id })
        #expect(item.name == "History" && item.selected == history.selected && item.app == "com.google.Chrome")
        #expect(item.note == "5 visits")
        #expect(PrivacyCategory(item: item.id) == .chromiumHistory)
        #expect(PrivacyCategory(item: "nothing") == nil)
        let local = try #require(finds.find(.chromiumLocalStorage, place.personal))
        #expect(personal.items.first { $0.id == local.id }?.selected == false)

        // What a command clears is never placed at the home folder, whose every file leaving it out would leave out.
        let macOS = try #require(groups.last)
        #expect(!macOS.items.isEmpty && macOS.items.allSatisfy { $0.path != place.home && $0.path.hasPrefix(place.home + "/") })
        let recents = try #require(finds.find(.finderRecents))
        #expect(macOS.items.first { $0.id == recents.id }?.path == place.home + "/Library/Preferences/com.apple.finder.plist")
        let thumbnails = PrivacyFind(profile: nil, category: .quickLookThumbnails, paths: [])
        #expect(PrivacyResults.place(thumbnails, home: place.home, cache: "/var/folders/xy/C")
                    == "/var/folders/xy/C/com.apple.QuickLook.thumbnailcache")
    }

    @Test("Only the finds asked for are cleared, as one Activity entry written first")
    func clearing() throws {
        let place = try PrivacyHome()
        let finds = place.scanner().scan()
        let history = try #require(finds.find(.chromiumHistory, place.personal))
        let cookies = try #require(finds.find(.firefoxCookies, place.firefox))
        let chosen = PrivacyResults.chosen([history.id, cookies.id, "chromium-history:/not/there"], from: finds)
        #expect(chosen.map(\.id) == [history.id, cookies.id])

        let ledger = try Ledger(file: nil)
        let report = try PrivacyResults.clear(chosen, with: place.cleaner(ScriptedRunner().runner), ledger: ledger)
        #expect(report.tools == [.privacy] && report.skipped.isEmpty && report.removedFiles > 0 && report.cleared == 2)
        #expect(Walker.Item.at(place.personal + "/History") == nil)
        #expect(Walker.Item.at(place.work + "/History") != nil)
        #expect(Walker.Item.at(place.firefox + "/cookies.sqlite") == nil)

        let entry = try #require(try ledger.page().entries.first)
        #expect(entry.tool == .privacy && entry.planned == 2 && entry.finished != nil)
        #expect(entry.removedFiles == report.removedFiles)
    }
}
