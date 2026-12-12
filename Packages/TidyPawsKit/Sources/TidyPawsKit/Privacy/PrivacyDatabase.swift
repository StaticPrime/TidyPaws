import Foundation
import SQLite3

/// Something went wrong with a browser's or macOS's database.
struct PrivacyDatabaseError: Error, LocalizedError, Sendable {
    let reason: String

    init(_ reason: String) { self.reason = reason }

    var errorDescription: String? { reason }
}

/// A browser's or macOS's own SQLite database, opened only as long as it's needed: to read, changing nothing, or to
/// take rows out so nothing of them is left in the file. It isn't safe to use from two threads at once, and it's
/// never kept: each is opened, used and closed in one go.
final class PrivacyDatabase {
    private let handle: OpaquePointer
    private static let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    /// SQLite never follows a link to the file, nor to its `-wal` or `-journal`.
    private static let noFollow: Int32 = 0x0100_0000

    private init(_ handle: OpaquePointer) {
        self.handle = handle
    }

    deinit {
        sqlite3_close_v2(handle)
    }

    private static func open(_ name: String, flags: Int32, busy: Int32) -> PrivacyDatabase? {
        var opened: OpaquePointer?
        guard sqlite3_open_v2(name, &opened, flags | SQLITE_OPEN_NOMUTEX | noFollow, nil) == SQLITE_OK,
              let opened else {
            sqlite3_close_v2(opened)
            return nil
        }
        sqlite3_busy_timeout(opened, busy)
        return PrivacyDatabase(opened)
    }

    /// Opens the database at `path` to read. `immutable` reads the file just as it is: no lock is taken and its
    /// `-wal` and `-shm` files are neither read nor written, so a browser that has it open is never disturbed, though
    /// what's only in the `-wal` file so far isn't seen. Otherwise it's opened read-only, `-wal` and all, as when the
    /// browser has been quit.
    static func reading(_ path: String, immutable: Bool) -> PrivacyDatabase? {
        guard PrivacyDisk.isFile(path),
              let escaped = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        let uri = "file:" + escaped + (immutable ? "?mode=ro&immutable=1" : "?mode=ro")
        guard let database = open(uri, flags: SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, busy: 250),
              (try? database.integer("SELECT COUNT(*) FROM sqlite_master")) != nil else { return nil }
        return database
    }

    /// Opens the database at `path` to change it. It has to be there already: nothing is made.
    static func writing(_ path: String) throws -> PrivacyDatabase {
        guard PrivacyDisk.isFile(path) else { throw PrivacyDatabaseError(Remover.goneReason) }
        guard let database = open(path, flags: SQLITE_OPEN_READWRITE, busy: 3000) else {
            throw PrivacyDatabaseError("It couldn’t be opened.")
        }
        return database
    }

    // MARK: Reading

    /// Runs SQL that returns no rows (several statements are fine).
    func execute(_ sql: String) throws {
        var message: UnsafeMutablePointer<CChar>?
        guard sqlite3_exec(handle, sql, nil, nil, &message) == SQLITE_OK else {
            let reason = message.map { String(cString: $0) } ?? lastError
            sqlite3_free(message)
            throw PrivacyDatabaseError(reason)
        }
    }

    /// Runs one statement with text values bound to its `?`s, handing each row to `read`.
    func query(_ sql: String, _ values: [String] = [], _ read: (OpaquePointer) throws -> Void = { _ in }) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(handle, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw PrivacyDatabaseError(lastError)
        }
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() {
            guard sqlite3_bind_text(statement, Int32(index + 1), value, -1, Self.transient) == SQLITE_OK else {
                throw PrivacyDatabaseError(lastError)
            }
        }
        while true {
            let status = sqlite3_step(statement)
            if status == SQLITE_DONE { return }
            guard status == SQLITE_ROW else { throw PrivacyDatabaseError(lastError) }
            try read(statement)
        }
    }

    /// The first column of the first row, as a whole number.
    func integer(_ sql: String) throws -> Int {
        var found = 0
        try query(sql) { found = Int(sqlite3_column_int64($0, 0)) }
        return found
    }

    /// The first column of every row, as text.
    func strings(_ sql: String) throws -> [String] {
        var found: [String] = []
        try query(sql) { statement in
            if let text = sqlite3_column_text(statement, 0) { found.append(String(cString: text)) }
        }
        return found
    }

    func hasTable(_ name: String) -> Bool {
        var found = false
        try? query("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", [name]) { _ in found = true }
        return found
    }

    func columns(of table: String) -> Set<String> {
        guard hasTable(table) else { return [] }
        var found: Set<String> = []
        try? query("SELECT name FROM pragma_table_info(?)", [table]) { statement in
            if let text = sqlite3_column_text(statement, 0) { found.insert(String(cString: text)) }
        }
        return found
    }

    private var lastError: String { String(cString: sqlite3_errmsg(handle)) }

    // MARK: Counting

    /// What `sql` counts in the database at `path`, read as `reading` does; nil when it can't be read or the table
    /// isn't there.
    static func count(_ path: String, _ sql: String, immutable: Bool) -> Int? {
        guard let database = reading(path, immutable: immutable) else { return nil }
        return try? database.integer(sql)
    }

    // MARK: Clearing

    /// Takes rows out of the database at `path` so they're gone from the file, not just from its index: with
    /// `secure_delete` on, which writes over what's deleted, in one transaction, which is kept whole or not at all;
    /// then what's in the `-wal` file is written back and the file emptied, and VACUUM rebuilds the database without
    /// the space the rows took. `count` measures the rows before and after; `work` deletes them. Returns how many
    /// went and how much smaller the database and its `-wal` file got.
    static func clear(_ path: String, count: (PrivacyDatabase) throws -> Int,
                      work: (PrivacyDatabase) throws -> Void) throws -> (rows: Int, freed: Int64) {
        let before = PrivacyDisk.measure(PrivacyDisk.database(path)).bytes
        var removed = 0
        do {
            let database = try writing(path)
            try database.execute("PRAGMA secure_delete = ON")
            let rows = try count(database)
            try database.execute("BEGIN IMMEDIATE")
            do {
                try work(database)
                try database.execute("COMMIT")
            } catch {
                try? database.execute("ROLLBACK")
                throw error
            }
            removed = max(0, rows - (try count(database)))
            // The rows are gone and written over already: what follows only gives back the space.
            try? database.execute("PRAGMA wal_checkpoint(TRUNCATE)")
            try? database.execute("VACUUM")
            try? database.execute("PRAGMA wal_checkpoint(TRUNCATE)")
        }
        let after = PrivacyDisk.measure(PrivacyDisk.database(path)).bytes
        return (removed, max(0, before - after))
    }
}
