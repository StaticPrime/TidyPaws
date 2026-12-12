import Foundation
import Testing
@testable import TidyPawsKit

@Suite("Scheduled scans")
struct ScheduleTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func date(_ text: String) -> Date { try! Date(text + "Z", strategy: .iso8601) }

    @Test("Off is never due, and turning it on doesn't look at once")
    func off() {
        let now = date("2026-12-14T13:00:00")
        #expect(!ScanSchedule(isOn: false, every: .day).isDue(since: .distantPast, now: now, calendar: calendar))
        // Turned on at 13:00 on a Monday, for Mondays at noon: the first look is next Monday.
        let weekly = ScanSchedule(isOn: true, every: .week, hour: 12, weekday: 2)
        #expect(!weekly.isDue(since: now, now: date("2026-12-14T18:00:00"), calendar: calendar))
        #expect(!weekly.isDue(since: now, now: date("2026-12-21T11:59:00"), calendar: calendar))
        #expect(weekly.isDue(since: now, now: date("2026-12-21T12:00:00"), calendar: calendar))
    }

    @Test("Each time comes once, and times missed come to one look")
    func once() {
        let daily = ScanSchedule(isOn: true, every: .day, hour: 9, minute: 30)
        let looked = date("2026-12-14T09:31:00")
        #expect(!daily.isDue(since: looked, now: date("2026-12-14T20:00:00"), calendar: calendar))
        #expect(daily.isDue(since: looked, now: date("2026-12-15T09:30:00"), calendar: calendar))
        // Asleep for three days: one look on waking, then none until the next time.
        let woke = date("2026-12-18T08:00:00")
        #expect(daily.isDue(since: looked, now: woke, calendar: calendar))
        #expect(!daily.isDue(since: woke, now: date("2026-12-18T09:00:00"), calendar: calendar))
    }

    @Test("Monthly on the day, and out-of-range values are brought into range")
    func monthly() throws {
        let monthly = ScanSchedule(isOn: true, every: .month, hour: 8, day: 1)
        #expect(monthly.latest(before: date("2026-12-01T08:00:00"), calendar: calendar) == date("2026-12-01T08:00:00"))
        #expect(monthly.latest(before: date("2026-12-01T07:59:00"), calendar: calendar) == date("2026-11-01T08:00:00"))
        let odd = try JSONDecoder().decode(ScanSchedule.self, from: Data(#"{"isOn":true,"hour":30,"day":31,"weekday":0}"#.utf8))
        #expect(odd.isOn && odd.hour == 23 && odd.day == 28 && odd.weekday == 1 && odd.every == .week)
        #expect(try JSONDecoder().decode(TidySettings.self, from: Data("{}".utf8)).schedule == ScanSchedule())
    }
}
