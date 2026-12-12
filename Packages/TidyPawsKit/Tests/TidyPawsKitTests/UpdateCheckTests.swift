import Foundation
import Testing
@testable import TidyPawsKit

/// When TidyPaws Helper checks GitHub for a new version of TidyPaws, and what it does about one.
struct UpdateScheduleTests {
    static let t0 = Date(timeIntervalSince1970: 1_765_280_000)
    static let hour: TimeInterval = 60 * 60

    @Test("the first check is due at once, as TidyPaws Helper starts, and is the startup one")
    func startup() {
        let schedule = UpdateSchedule()
        #expect(schedule.nextCheck == nil)
        #expect(schedule.isDue(at: Self.t0))
        #expect(schedule.kind == .startup)
    }

    @Test("after GitHub answers, the next check is a day later and is a day's: catches a day counted from TidyPaws Helper starting")
    func daily() {
        var schedule = UpdateSchedule()
        schedule.answered(at: Self.t0)
        #expect(schedule.nextCheck == Self.t0.addingTimeInterval(UpdateSchedule.day))
        #expect(!schedule.isDue(at: Self.t0.addingTimeInterval(23 * Self.hour)))
        #expect(schedule.isDue(at: Self.t0.addingTimeInterval(24 * Self.hour)))
        #expect(schedule.kind == .daily)
        // Each answer starts the day again.
        let later = Self.t0.addingTimeInterval(25 * Self.hour)
        schedule.answered(at: later)
        #expect(schedule.nextCheck == later.addingTimeInterval(UpdateSchedule.day))
        #expect(!schedule.isDue(at: later.addingTimeInterval(Self.hour)))
    }

    @Test("a Mac that slept through the day is due on waking; one that slept less isn't")
    func waking() {
        var schedule = UpdateSchedule()
        schedule.answered(at: Self.t0)
        #expect(schedule.isDue(at: Self.t0.addingTimeInterval(3 * UpdateSchedule.day)))
        #expect(!schedule.isDue(at: Self.t0.addingTimeInterval(8 * Self.hour)))
    }

    @Test("a check GitHub doesn't answer is tried again an hour later, as the same kind: catches an offline login losing the startup check's kind")
    func unanswered() {
        var schedule = UpdateSchedule()
        schedule.failed(at: Self.t0)
        #expect(schedule.nextCheck == Self.t0.addingTimeInterval(Self.hour))
        #expect(!schedule.isDue(at: Self.t0.addingTimeInterval(30 * 60)))
        #expect(schedule.isDue(at: Self.t0.addingTimeInterval(Self.hour)))
        #expect(schedule.kind == .startup, "the retry of the startup check still only shows")
        let answered = Self.t0.addingTimeInterval(Self.hour)
        schedule.answered(at: answered)
        #expect(schedule.lastFailure == nil && schedule.nextCheck == answered.addingTimeInterval(UpdateSchedule.day))
        schedule.failed(at: answered.addingTimeInterval(UpdateSchedule.day))
        #expect(schedule.kind == .daily, "the retry of a day's check still asks")
        #expect(schedule.nextCheck == answered.addingTimeInterval(UpdateSchedule.day + Self.hour))
    }

    @Test("a clock set back past the last check makes one due at once, rather than a day and more later")
    func clockSetBack() {
        var schedule = UpdateSchedule()
        schedule.answered(at: Self.t0)
        #expect(schedule.isDue(at: Self.t0.addingTimeInterval(-2 * Self.hour)))
    }

    @Test("a shorter day, for debug runs: the retry is never longer than the day")
    func shorterDay() {
        var schedule = UpdateSchedule(interval: 30)
        #expect(schedule.retryDelay == 30)
        schedule.answered(at: Self.t0)
        #expect(schedule.isDue(at: Self.t0.addingTimeInterval(30)))
    }

    @Test("a day's check that finds a new version asks, one question at a time; the startup check only shows it; no new version, nothing")
    func responses() {
        #expect(UpdateSchedule.response(to: .daily, found: true, isAsking: false) == .ask)
        #expect(UpdateSchedule.response(to: .daily, found: true, isAsking: true) == .show)
        #expect(UpdateSchedule.response(to: .startup, found: true, isAsking: false) == .show)
        #expect(UpdateSchedule.response(to: .startup, found: false, isAsking: false) == .nothing)
        #expect(UpdateSchedule.response(to: .daily, found: false, isAsking: true) == .nothing)
    }

    @Test("Check for Updates… always asks about a new version, even while the question is open: catches a click that seems to do nothing")
    func manualResponses() {
        #expect(UpdateSchedule.response(to: .manual, found: true, isAsking: false) == .ask)
        #expect(UpdateSchedule.response(to: .manual, found: true, isAsking: true) == .ask)
        #expect(UpdateSchedule.response(to: .manual, found: false, isAsking: false) == .nothing)
    }

    static func manifest(_ version: String, url: String = "https://github.com/StaticPrime/TidyPaws/releases/download/v9/TidyPaws.pkg",
                         minimumSystemVersion: String? = nil) -> Data {
        var object: [String: Any] = ["version": version, "url": url, "size": 3_795_190, "sha256": String(repeating: "ab", count: 32)]
        if let minimumSystemVersion { object["minimumSystemVersion"] = minimumSystemVersion }
        return try! JSONSerialization.data(withJSONObject: object)
    }

    @Test("update.json read as TidyPaws's app reads it: a newer version, none for the same or an older one or one needing a newer macOS")
    func reading() throws {
        let sonoma = OperatingSystemVersion(majorVersion: 14, minorVersion: 6, patchVersion: 0)
        #expect(try UpdateCheck.newerVersion(in: Self.manifest("1.0.2"), over: "1.0.1", system: sonoma) == "1.0.2")
        #expect(try UpdateCheck.newerVersion(in: Self.manifest("1.10.0"), over: "1.9", system: sonoma) == "1.10.0")
        #expect(try UpdateCheck.newerVersion(in: Self.manifest("1.0.1"), over: "1.0.1", system: sonoma) == nil)
        #expect(try UpdateCheck.newerVersion(in: Self.manifest("1.0.0"), over: "1.0.1", system: sonoma) == nil)
        #expect(try UpdateCheck.newerVersion(in: Self.manifest("2.0", minimumSystemVersion: "15.0"), over: "1.0.1", system: sonoma) == nil)
    }

    @Test("unusable update information is a check that went unanswered: catches an installer from elsewhere counting as an update")
    func unusable() throws {
        #expect(throws: (any Error).self) { try UpdateCheck.newerVersion(in: Data("<html>".utf8), over: "1.0.1") }
        #expect(throws: (any Error).self) {
            try UpdateCheck.newerVersion(in: Self.manifest("9.0", url: "https://downloads.example.net/TidyPaws.pkg"), over: "1.0.1")
        }
        #expect(throws: (any Error).self) { try UpdateCheck.newerVersion(in: Self.manifest("9.0"), over: "") }
        // A test server on this Mac, as debug runs give with -UpdateFeedURL.
        #expect(try UpdateCheck.newerVersion(in: Self.manifest("9.0", url: "http://127.0.0.1:8765/TidyPaws.pkg"), over: "1.0.1",
                                             trustedHosts: ["127.0.0.1", "github.com"]) == "9.0")
    }
}

