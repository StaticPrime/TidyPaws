import Foundation

/// The reminder to wipe the screen, keyboard and trackpad, for those who want one: two weeks after the screen was last
/// cleaned with Screen Cleaning, or after the reminder was turned on or last sent, and only during the day.
public enum ScreenCleaningReminder {
    public static let interval: TimeInterval = 14 * 24 * 60 * 60
    /// The hours it may be sent in, so it never arrives in the night.
    public static let hours = 9..<19

    /// Whether it's due at `now`, counting from the latest of `dates`; never when none is known.
    public static func isDue(since dates: [Date?], now: Date, calendar: Calendar = .current) -> Bool {
        guard let from = dates.compactMap({ $0 }).max() else { return false }
        return now.timeIntervalSince(from) >= interval && hours.contains(calendar.component(.hour, from: now))
    }
}
