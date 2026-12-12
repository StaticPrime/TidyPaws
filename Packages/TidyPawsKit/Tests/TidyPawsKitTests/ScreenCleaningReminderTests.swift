import Foundation
import Testing
@testable import TidyPawsKit

@Suite("The Screen Cleaning reminder")
struct ScreenCleaningReminderTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    @Test("It's due two weeks after the latest date known, during the day only, and never with no date at all")
    func due() {
        let cleaned = date(1, 12)
        #expect(!ScreenCleaningReminder.isDue(since: [cleaned], now: date(14, 12), calendar: calendar))
        #expect(ScreenCleaningReminder.isDue(since: [cleaned], now: date(15, 12), calendar: calendar))
        // Not in the night, even when it's long overdue.
        #expect(!ScreenCleaningReminder.isDue(since: [cleaned], now: date(20, 3), calendar: calendar))
        #expect(!ScreenCleaningReminder.isDue(since: [cleaned], now: date(20, 19), calendar: calendar))
        #expect(ScreenCleaningReminder.isDue(since: [cleaned], now: date(20, 9), calendar: calendar))
        // Cleaning the screen since the last reminder starts the count again.
        #expect(!ScreenCleaningReminder.isDue(since: [cleaned, date(10, 12)], now: date(20, 12), calendar: calendar))
        #expect(ScreenCleaningReminder.isDue(since: [nil, cleaned], now: date(20, 12), calendar: calendar))
        #expect(!ScreenCleaningReminder.isDue(since: [nil, nil], now: date(20, 12), calendar: calendar))
    }

    @Test("Settings saved before the reminder existed leave it off, and keep when the screen was last cleaned")
    func settings() throws {
        let old = try JSONDecoder().decode(TidySettings.self, from: Data(#"{"watchesApps": false}"#.utf8))
        #expect(!old.remindsToCleanScreen)
        #expect(old.screenCleanedAt == nil)
        var settings = TidySettings()
        settings.remindsToCleanScreen = true
        settings.screenCleanedAt = Date(timeIntervalSince1970: 1_800_000_000)
        let again = try JSONDecoder().decode(TidySettings.self, from: JSONEncoder().encode(settings))
        #expect(again == settings)
    }
}
