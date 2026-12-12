import Foundation

/// A Time Machine snapshot kept on the startup disk. Time Machine removes each one itself after 24 hours, and macOS
/// counts the space they hold as purgeable, so deleting them is only worth it when space is short now.
public struct LocalSnapshot: Codable, Sendable, Equatable, Hashable, Identifiable, Comparable {
    /// Its full name, as `com.apple.TimeMachine.2026-12-10-101500.local`.
    public var name: String
    /// The `2026-12-10-101500` in its name, which is what `tmutil deletelocalsnapshots` takes.
    public var stamp: String
    public var date: Date

    public var id: String { name }

    public init(name: String, stamp: String, date: Date) {
        self.name = name
        self.stamp = stamp
        self.date = date
    }

    public static func < (a: LocalSnapshot, b: LocalSnapshot) -> Bool { a.date < b.date }
}

/// Listing, deleting and thinning Time Machine's local snapshots, through tmutil. Only listing is run here; the
/// commands that remove snapshots are built for the admin tool.
public enum LocalSnapshots {
    static let tmutil = "/usr/bin/tmutil"
    static let prefix = "com.apple.TimeMachine."
    static let suffix = ".local"

    /// Lists the startup disk's snapshots. It only looks.
    public static let listCommand = ToolCommand(program: tmutil, arguments: ["listlocalsnapshots", "/"], timeout: 60)

    /// The startup disk's Time Machine snapshots, oldest first; nil when tmutil couldn't say.
    public static func list(runner: CommandRunner, timeZone: TimeZone = .current) -> [LocalSnapshot]? {
        let outcome = runner.run(listCommand)
        return outcome.succeeded ? parse(outcome.output, timeZone: timeZone) : nil
    }

    /// The Time Machine snapshots in what `tmutil listlocalsnapshots` printed, oldest first. Its heading, and the
    /// snapshots macOS makes for its own updates, aren't Time Machine's and are passed over. The names give the time
    /// on this Mac's clock, so `timeZone` is the Mac's own.
    public static func parse(_ output: String, timeZone: TimeZone = .current) -> [LocalSnapshot] {
        var seen: Set<String> = []
        return output.split(whereSeparator: \.isNewline).compactMap { line -> LocalSnapshot? in
            let name = line.trimmingCharacters(in: .whitespaces)
            guard name.hasPrefix(prefix), name.hasSuffix(suffix),
                  name.count == prefix.count + 17 + suffix.count else { return nil }
            let stamp = String(name.dropFirst(prefix.count).dropLast(suffix.count))
            guard let date = date(stamp, timeZone: timeZone), seen.insert(stamp).inserted else { return nil }
            return LocalSnapshot(name: name, stamp: stamp, date: date)
        }.sorted()
    }

    /// The time a stamp such as `2026-12-10-101500` stands for. Only digits in that exact shape are taken, as the
    /// stamp is handed to tmutil.
    public static func date(_ stamp: String, timeZone: TimeZone = .current) -> Date? {
        let shape = Array("dddd-dd-dd-dddddd")
        let characters = Array(stamp)
        guard characters.count == shape.count,
              zip(characters, shape).allSatisfy({ $1 == "d" ? $0.isASCII && $0.isNumber : $0 == $1 }) else { return nil }
        func number(_ from: Int, _ length: Int) -> Int { Int(String(characters[from..<from + length]))! }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = DateComponents(year: number(0, 4), month: number(5, 2), day: number(8, 2), hour: number(11, 2),
                                   minute: number(13, 2), second: number(15, 2))
        guard parts.isValidDate(in: calendar) else { return nil }
        return calendar.date(from: parts)
    }

    /// Deletes each of these snapshots, one command apiece: `tmutil deletelocalsnapshots <stamp>`. Only an
    /// administrator may, so these are for the admin tool. A stamp that isn't in tmutil's shape is left out.
    public static func deleteCommands(for snapshots: [LocalSnapshot]) -> [ToolCommand] {
        var seen: Set<String> = []
        return snapshots.filter { date($0.stamp) != nil && seen.insert($0.stamp).inserted }.map {
            ToolCommand(program: tmutil, arguments: ["deletelocalsnapshots", $0.stamp], timeout: 300)
        }
    }

    /// Asks Time Machine to free about `bytes` from the startup disk's snapshots, at urgency 4, the most urgent:
    /// `tmutil thinlocalsnapshots / <bytes> 4`. It's for when space is critically low; Time Machine chooses which
    /// snapshots go. tmutil's manual doesn't list it among the verbs that need root.
    public static func thinCommand(freeing bytes: Int64) -> ToolCommand {
        ToolCommand(program: tmutil, arguments: ["thinlocalsnapshots", "/", String(max(bytes, 0)), "4"], timeout: 600)
    }
}
