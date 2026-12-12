import Foundation

/// One clean-up, as Activity lists it.
public struct ActivityEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: Int64
    public var tool: Tool
    public var started: Date
    /// Nil when it was cut short: TidyPaws closed before it was through.
    public var finished: Date?
    /// How many items were chosen.
    public var planned: Int
    public var freed: Int64
    public var trashedBytes: Int64
    public var removedFiles: Int
    public var skipped: [Skip]
    public var trashed: [TrashedEntry]

    public init(id: Int64, tool: Tool, started: Date, finished: Date?, planned: Int, freed: Int64, trashedBytes: Int64,
                removedFiles: Int, skipped: [Skip], trashed: [TrashedEntry]) {
        self.id = id
        self.tool = tool
        self.started = started
        self.finished = finished
        self.planned = planned
        self.freed = freed
        self.trashedBytes = trashedBytes
        self.removedFiles = removedFiles
        self.skipped = skipped
        self.trashed = trashed
    }
}

/// Something a clean-up moved to the Trash.
public struct TrashedEntry: Codable, Sendable, Equatable, Identifiable {
    public var id: Int64
    public var original: String
    public var location: String
    public var bytes: Int64
    /// When it was put back.
    public var putBack: Date?
    /// It's no longer in the Trash, which has been emptied since, so it can't be put back.
    public var gone: Bool

    public init(id: Int64, original: String, location: String, bytes: Int64, putBack: Date? = nil, gone: Bool = false) {
        self.id = id
        self.original = original
        self.location = location
        self.bytes = bytes
        self.putBack = putBack
        self.gone = gone
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(id: container.decode(Int64.self, forKey: .id), original: container.decode(String.self, forKey: .original),
                      location: container.decode(String.self, forKey: .location),
                      bytes: container.decode(Int64.self, forKey: .bytes),
                      putBack: container.decodeIfPresent(Date.self, forKey: .putBack),
                      gone: container.decodeIfPresent(Bool.self, forKey: .gone) ?? false)
    }
}

public struct ActivityTotals: Codable, Sendable, Equatable {
    /// Space freed by every clean-up.
    public var freed: Int64
    public var freedThisMonth: Int64
    /// What's still in the Trash from clean-ups, which frees space once the Trash is emptied.
    public var inTrash: Int64
    public var cleanups: Int

    public init(freed: Int64 = 0, freedThisMonth: Int64 = 0, inTrash: Int64 = 0, cleanups: Int = 0) {
        self.freed = freed
        self.freedThisMonth = freedThisMonth
        self.inTrash = inTrash
        self.cleanups = cleanups
    }
}

public struct ActivityPage: Codable, Sendable, Equatable {
    public var entries: [ActivityEntry]
    public var totals: ActivityTotals

    public init(entries: [ActivityEntry] = [], totals: ActivityTotals = ActivityTotals()) {
        self.entries = entries
        self.totals = totals
    }
}

/// TidyPaws' record of what it removed, kept only on this Mac: each clean-up is written down before anything is
/// removed, then what happened once it's through, with where everything moved to the Trash went so it can be put back.
public final class Ledger: @unchecked Sendable {
    // The database is only ever used with the lock held.
    private let database: SQLiteDatabase
    private let lock = NSLock()

    static let schema = """
        CREATE TABLE IF NOT EXISTS actions (
            id INTEGER PRIMARY KEY,
            tool TEXT NOT NULL,
            started REAL NOT NULL,
            finished REAL,
            planned TEXT NOT NULL,
            freed INTEGER NOT NULL DEFAULT 0,
            trashed_bytes INTEGER NOT NULL DEFAULT 0,
            removed_files INTEGER NOT NULL DEFAULT 0,
            skipped TEXT NOT NULL DEFAULT '[]'
        );
        CREATE TABLE IF NOT EXISTS trashed (
            id INTEGER PRIMARY KEY,
            action INTEGER NOT NULL,
            original TEXT NOT NULL,
            location TEXT NOT NULL,
            bytes INTEGER NOT NULL,
            device INTEGER NOT NULL,
            inode INTEGER NOT NULL,
            put_back REAL
        );
        CREATE INDEX IF NOT EXISTS trashed_action ON trashed (action);
        """

    static let goneReason = "It’s no longer in the Trash."
    static let takenReason = "Something else is where it was."

    /// Opens the ledger in `file`, or in memory when it's nil.
    public init(file: URL?) throws {
        database = try SQLiteDatabase(file: file)
        try database.execute(Self.schema)
    }

    /// Where the Helper keeps it.
    public static func file(home: String = NSHomeDirectory()) -> URL {
        TidyIdentifiers.supportFolder(home: home).appendingPathComponent("TidyPaws.sqlite")
    }

    private func locked<T>(_ work: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try work()
    }

    /// Writes down a clean-up about to start. Returns its entry, for `finish`.
    public func begin(tool: Tool, planned: [String], at date: Date = Date()) throws -> Int64 {
        try locked {
            try database.run("INSERT INTO actions (tool, started, planned) VALUES (?, ?, ?)",
                             [.text(tool.rawValue), .real(date.timeIntervalSince1970), .text(Self.json(planned))])
            return database.lastInsertedRow
        }
    }

    /// Writes down how a clean-up went.
    public func finish(_ entry: Int64, report: CleanReport, trashed: [TrashedItem], at date: Date = Date()) throws {
        try locked {
            try database.transaction {
                try database.run("""
                    UPDATE actions SET finished = ?, freed = ?, trashed_bytes = ?, removed_files = ?, skipped = ?
                    WHERE id = ?
                    """, [.real(date.timeIntervalSince1970), .integer(report.freed), .integer(report.trashedBytes),
                          .int(report.removedFiles), .text(Self.json(report.skipped)), .integer(entry)])
                for item in trashed {
                    try database.run("""
                        INSERT INTO trashed (action, original, location, bytes, device, inode) VALUES (?, ?, ?, ?, ?, ?)
                        """, [.integer(entry), .text(item.original), .text(item.location), .integer(item.bytes),
                              .integer(Int64(item.device)), .integer(Int64(bitPattern: item.inode))])
                }
            }
        }
    }

    /// The newest clean-ups, and the totals of all of them.
    public func page(limit: Int = 100, now: Date = Date(), calendar: Calendar = .current) throws -> ActivityPage {
        try locked {
            var entries: [ActivityEntry] = []
            try database.query("""
                SELECT id, tool, started, finished, planned, freed, trashed_bytes, removed_files, skipped
                FROM actions ORDER BY id DESC LIMIT ?
                """, [.int(limit)]) { row in
                // A clean-up by a tool this version doesn't know of (a newer TidyPaws's) is left out.
                guard let tool = Tool(rawValue: row.text(1) ?? "") else { return }
                entries.append(ActivityEntry(
                    id: row.integer(0), tool: tool, started: Date(timeIntervalSince1970: row.real(2)),
                    finished: row.isNull(3) ? nil : Date(timeIntervalSince1970: row.real(3)),
                    planned: Self.decode([String].self, row.text(4))?.count ?? 0, freed: row.integer(5),
                    trashedBytes: row.integer(6), removedFiles: row.int(7),
                    skipped: Self.decode([Skip].self, row.text(8)) ?? [], trashed: []))
            }
            if let oldest = entries.map(\.id).min() {
                var trashed: [Int64: [TrashedEntry]] = [:]
                try database.query("""
                    SELECT id, action, original, location, bytes, put_back, device, inode FROM trashed WHERE action >= ?
                    ORDER BY id
                    """, [.integer(oldest)]) { row in
                    let putBack = row.isNull(5) ? nil : Date(timeIntervalSince1970: row.real(5))
                    let location = row.text(3) ?? ""
                    trashed[row.integer(1), default: []].append(TrashedEntry(
                        id: row.integer(0), original: row.text(2) ?? "", location: location, bytes: row.integer(4),
                        putBack: putBack,
                        gone: putBack == nil && !Self.isStill(at: location, device: row.integer(6), inode: row.integer(7))))
                }
                for index in entries.indices { entries[index].trashed = trashed[entries[index].id] ?? [] }
            }
            var totals = ActivityTotals()
            try database.query("SELECT COALESCE(SUM(freed), 0), COUNT(*) FROM actions WHERE finished IS NOT NULL") { row in
                totals.freed = row.integer(0)
                totals.cleanups = row.int(1)
            }
            let month = calendar.dateInterval(of: .month, for: now)?.start ?? now
            try database.query("SELECT COALESCE(SUM(freed), 0) FROM actions WHERE finished IS NOT NULL AND started >= ?",
                               [.real(month.timeIntervalSince1970)]) { row in totals.freedThisMonth = row.integer(0) }
            // Only what's still there: the Trash may have been emptied since.
            try database.query("SELECT location, bytes, device, inode FROM trashed WHERE put_back IS NULL") { row in
                if Self.isStill(at: row.text(0) ?? "", device: row.integer(2), inode: row.integer(3)) {
                    totals.inTrash += row.integer(1)
                }
            }
            return ActivityPage(entries: entries, totals: totals)
        }
    }

    /// Puts back what clean-ups moved to the Trash: only what's still there, and only where nothing has taken its place.
    /// Returns what couldn't be put back, and why.
    public func putBack(_ ids: [Int64], now: Date = Date()) throws -> [Skip] {
        try locked {
            var skipped: [Skip] = []
            for id in ids {
                var found: (original: String, location: String, device: Int64, inode: Int64)?
                try database.query("""
                    SELECT original, location, device, inode FROM trashed WHERE id = ? AND put_back IS NULL
                    """, [.integer(id)]) { row in
                    found = (row.text(0) ?? "", row.text(1) ?? "", row.integer(2), row.integer(3))
                }
                guard let found else { continue }
                guard Self.isStill(at: found.location, device: found.device, inode: found.inode) else {
                    skipped.append(Skip(path: found.original, reason: Self.goneReason))
                    continue
                }
                let folder = (found.original as NSString).deletingLastPathComponent
                do {
                    try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
                } catch {
                    skipped.append(Skip(path: found.original, reason: error.localizedDescription))
                    continue
                }
                // Never over anything: RENAME_EXCL fails if something is there.
                guard renamex_np(found.location, found.original, UInt32(RENAME_EXCL)) == 0 else {
                    let reason = errno == EEXIST ? Self.takenReason : String(cString: strerror(errno))
                    skipped.append(Skip(path: found.original, reason: reason))
                    continue
                }
                try database.run("UPDATE trashed SET put_back = ? WHERE id = ?",
                                 [.real(now.timeIntervalSince1970), .integer(id)])
            }
            return skipped
        }
    }

    /// Whether what was moved to the Trash is still where it went.
    static func isStill(at location: String, device: Int64, inode: Int64) -> Bool {
        guard !location.isEmpty, let item = Walker.Item.at(location) else { return false }
        return Int64(item.device) == device && Int64(bitPattern: item.inode) == inode
    }

    private static func json(_ value: some Encodable) -> String {
        (try? JSONEncoder().encode(value)).flatMap { String(data: $0, encoding: .utf8) } ?? "[]"
    }

    private static func decode<T: Decodable>(_ type: T.Type, _ text: String?) -> T? {
        text.flatMap { try? JSONDecoder().decode(type, from: Data($0.utf8)) }
    }
}
