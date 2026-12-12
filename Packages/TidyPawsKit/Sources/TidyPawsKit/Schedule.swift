import Foundation

/// When TidyPaws Helper looks for junk by itself, if the person asks it to. It only ever looks: what it finds waits in
/// TidyPaws, a notification says how much there is, and nothing is removed until the person chooses Clean.
public struct ScanSchedule: Codable, Sendable, Equatable {
    public enum Frequency: String, Codable, Sendable, CaseIterable {
        case day, week, month
    }

    public var isOn: Bool
    public var every: Frequency
    public var hour: Int
    public var minute: Int
    /// For a weekly one, 1 being Sunday.
    public var weekday: Int
    /// For a monthly one, from 1 to 28, so that every month has it.
    public var day: Int

    /// Finds smaller than this, in what's ticked to begin with, aren't worth a notification.
    public static let worthMentioning: Int64 = 100_000_000

    public init(isOn: Bool = false, every: Frequency = .week, hour: Int = 12, minute: Int = 0, weekday: Int = 2,
                day: Int = 1) {
        self.isOn = isOn
        self.every = every
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
        self.weekday = min(max(weekday, 1), 7)
        self.day = min(max(day, 1), 28)
    }

    /// Every field has a default, and a value out of range is brought back into it.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = ScanSchedule()
        self.init(isOn: try container.decodeIfPresent(Bool.self, forKey: .isOn) ?? defaults.isOn,
                  every: try container.decodeIfPresent(Frequency.self, forKey: .every) ?? defaults.every,
                  hour: try container.decodeIfPresent(Int.self, forKey: .hour) ?? defaults.hour,
                  minute: try container.decodeIfPresent(Int.self, forKey: .minute) ?? defaults.minute,
                  weekday: try container.decodeIfPresent(Int.self, forKey: .weekday) ?? defaults.weekday,
                  day: try container.decodeIfPresent(Int.self, forKey: .day) ?? defaults.day)
    }

    private var parts: DateComponents {
        var parts = DateComponents()
        parts.hour = hour
        parts.minute = minute
        if every == .week { parts.weekday = weekday }
        if every == .month { parts.day = day }
        return parts
    }

    /// The latest time at or before `now` that it falls on. It's looked for forwards, from a while back: Foundation's
    /// own search backwards passes over a monthly time on the day itself.
    public func latest(before now: Date, calendar: Calendar = .current) -> Date? {
        let unit: Calendar.Component = switch every {
        case .day: .day
        case .week: .weekOfYear
        case .month: .month
        }
        guard var from = calendar.date(byAdding: unit, value: -2, to: now) else { return nil }
        var latest: Date?
        while let time = next(after: from, calendar: calendar), time <= now {
            latest = time
            from = time
        }
        return latest
    }

    /// The next time after `now`.
    public func next(after now: Date, calendar: Calendar = .current) -> Date? {
        calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime)
    }

    /// Whether to look now: it's on, and one of its times has come since it last looked (or since it was set). Times
    /// missed while the Mac was asleep or off come to one look, the next time the Helper can.
    public func isDue(since looked: Date, now: Date, calendar: Calendar = .current) -> Bool {
        guard isOn, let latest = latest(before: now, calendar: calendar) else { return false }
        return latest > looked
    }
}
