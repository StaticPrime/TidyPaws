import Foundation
import SQLite3

/// Firefox keeps history, downloads and bookmarks together in `places.sqlite`, and the icons of all of them in
/// `favicons.sqlite`, so neither is ever deleted: rows are taken out one kind at a time, and what bookmarks use stays.
/// Tables Firefox has added or dropped over the years are only touched when they're there.
enum FirefoxPlaces {
    /// What Firefox records a download's visit as.
    static let downloadVisit = 7
    static let downloadAttributes = "SELECT id FROM moz_anno_attributes WHERE name LIKE 'downloads/%'"

    /// The places to keep: those a bookmark points to, or a keyword, which belongs to a bookmark.
    static func kept(_ database: PrivacyDatabase) -> String {
        var sql = "SELECT fk FROM moz_bookmarks WHERE fk IS NOT NULL"
        if database.hasTable("moz_keywords") {
            sql += " UNION SELECT place_id FROM moz_keywords WHERE place_id IS NOT NULL"
        }
        return sql
    }

    static func hasAnnotations(_ database: PrivacyDatabase) -> Bool {
        database.hasTable("moz_annos") && database.hasTable("moz_anno_attributes")
    }

    /// Checked before anything is taken out: without these, what's a bookmark can't be told.
    static func check(_ database: PrivacyDatabase) throws {
        guard ["moz_places", "moz_historyvisits", "moz_bookmarks"].allSatisfy(database.hasTable) else {
            throw PrivacyDatabaseError("Firefox’s history isn’t laid out as TidyPaws knows it, so it was left.")
        }
    }

    // MARK: History

    static func visits(_ database: PrivacyDatabase) throws -> Int {
        try database.integer("SELECT COUNT(*) FROM moz_historyvisits")
    }

    /// Takes out every visit, every place no bookmark uses, what was typed in the address bar and the downloads'
    /// notes, and leaves the bookmarks' own places without when they were visited.
    static func clearHistory(_ database: PrivacyDatabase) throws {
        try check(database)
        let keep = kept(database)
        let columns = database.columns(of: "moz_places")
        try database.execute("DELETE FROM moz_historyvisits")
        for table in ["moz_inputhistory", "moz_places_metadata", "moz_places_metadata_search_queries",
                      "moz_previews_tombstones", "moz_historyvisits_extra", "moz_hosts"] where database.hasTable(table) {
            try database.execute("DELETE FROM \(table)")
        }
        try deletePlaces(database, where: "id NOT IN (\(keep))", columns: columns)
        if hasAnnotations(database) {
            try database.execute("DELETE FROM moz_annos WHERE anno_attribute_id IN (\(downloadAttributes))")
        }
        var resets = ["visit_count = 0", "last_visit_date = NULL", "typed = 0"].filter { reset in
            columns.contains(String(reset.prefix { $0 != " " }))
        }
        if columns.contains("recalc_frecency") {
            resets.append("recalc_frecency = 1")
        } else if columns.contains("frecency") {
            // Older Firefox works out a place's frecency again when it's negative.
            resets.append("frecency = -1")
        }
        if !resets.isEmpty { try database.execute("UPDATE moz_places SET " + resets.joined(separator: ", ")) }
    }

    // MARK: Downloads

    /// The places that were downloaded: by their visits, or by the notes Firefox keeps of where each went.
    static func downloadPlaces(_ database: PrivacyDatabase) -> String {
        var sql = "SELECT place_id FROM moz_historyvisits WHERE visit_type = \(downloadVisit)"
        if hasAnnotations(database) {
            sql += " UNION SELECT place_id FROM moz_annos WHERE anno_attribute_id IN (\(downloadAttributes))"
        }
        return sql
    }

    static func downloads(_ database: PrivacyDatabase) throws -> Int {
        try database.integer("SELECT COUNT(*) FROM (\(downloadPlaces(database)))")
    }

    /// Takes out downloads' visits and notes, and the places only a download used.
    static func clearDownloads(_ database: PrivacyDatabase) throws {
        try check(database)
        let keep = kept(database)
        let columns = database.columns(of: "moz_places")
        try database.execute("CREATE TEMP TABLE tidypaws_downloads AS \(downloadPlaces(database))")
        defer { try? database.execute("DROP TABLE IF EXISTS temp.tidypaws_downloads") }
        try database.execute("DELETE FROM moz_historyvisits WHERE visit_type = \(downloadVisit)")
        if hasAnnotations(database) {
            try database.execute("DELETE FROM moz_annos WHERE anno_attribute_id IN (\(downloadAttributes))")
        }
        try deletePlaces(database, where: "id IN (SELECT place_id FROM temp.tidypaws_downloads) AND id NOT IN (\(keep)) "
                                    + "AND id NOT IN (SELECT place_id FROM moz_historyvisits)",
                         columns: columns)
    }

    /// Deletes the places `condition` picks that nothing else counts on, and what pointed to them.
    private static func deletePlaces(_ database: PrivacyDatabase, where condition: String, columns: Set<String>) throws {
        // Firefox counts what else points to a place, bookmarks and keywords among them.
        let unused = columns.contains("foreign_count") ? " AND foreign_count = 0" : ""
        try database.execute("DELETE FROM moz_places WHERE \(condition)\(unused)")
        for table in ["moz_annos", "moz_places_extra"] where database.hasTable(table) {
            try database.execute("DELETE FROM \(table) WHERE place_id NOT IN (SELECT id FROM moz_places)")
        }
        if database.hasTable("moz_origins"), columns.contains("origin_id") {
            try database.execute("DELETE FROM moz_origins WHERE id NOT IN "
                                 + "(SELECT origin_id FROM moz_places WHERE origin_id IS NOT NULL)")
            if database.columns(of: "moz_origins").contains("recalc_frecency") {
                try database.execute("UPDATE moz_origins SET recalc_frecency = 1")
            }
        }
    }

    // MARK: Icons

    /// The addresses of bookmarked pages, whose icons stay.
    static func bookmarked(_ places: PrivacyDatabase) throws -> Set<String> {
        try check(places)
        return Set(try places.strings("SELECT url FROM moz_places WHERE id IN (\(kept(places)))"))
    }

    /// How many pages have an icon and aren't bookmarked.
    static func icons(_ favicons: PrivacyDatabase, keeping keep: Set<String>) throws -> Int {
        try favicons.strings("SELECT page_url FROM moz_pages_w_icons").filter { !keep.contains($0) }.count
    }

    /// Takes out the icons of pages that aren't bookmarked. A site's own icon, `/favicon.ico`, isn't tied to its
    /// pages, so it stays for the sites bookmarks are on.
    static func clearIcons(_ favicons: PrivacyDatabase, keeping keep: Set<String>) throws {
        guard ["moz_icons", "moz_pages_w_icons", "moz_icons_to_pages"].allSatisfy(favicons.hasTable) else {
            throw PrivacyDatabaseError("Firefox’s icons aren’t laid out as TidyPaws knows them, so they were left.")
        }
        try favicons.execute("CREATE TEMP TABLE tidypaws_kept (url TEXT PRIMARY KEY)")
        defer { try? favicons.execute("DROP TABLE IF EXISTS temp.tidypaws_kept") }
        for url in keep { try favicons.query("INSERT OR IGNORE INTO temp.tidypaws_kept (url) VALUES (?)", [url]) }
        let unkept = "SELECT id FROM moz_pages_w_icons WHERE page_url NOT IN (SELECT url FROM temp.tidypaws_kept)"
        try favicons.execute("DELETE FROM moz_icons_to_pages WHERE page_id IN (\(unkept))")
        try favicons.execute("DELETE FROM moz_pages_w_icons WHERE id IN (\(unkept))")
        guard favicons.columns(of: "moz_icons").contains("root") else {
            try favicons.execute("DELETE FROM moz_icons WHERE id NOT IN (SELECT icon_id FROM moz_icons_to_pages)")
            return
        }
        try favicons.execute("DELETE FROM moz_icons WHERE root = 0 AND id NOT IN (SELECT icon_id FROM moz_icons_to_pages)")
        let sites = Set(keep.compactMap(origin))
        var stale: [Int64] = []
        try favicons.query("SELECT id, icon_url FROM moz_icons WHERE root = 1") { row in
            let url = sqlite3_column_text(row, 1).map { String(cString: $0) } ?? ""
            if !(origin(url).map(sites.contains) ?? false) { stale.append(sqlite3_column_int64(row, 0)) }
        }
        for start in stride(from: 0, to: stale.count, by: 500) {
            let ids = stale[start..<min(start + 500, stale.count)].map(String.init).joined(separator: ",")
            try favicons.execute("DELETE FROM moz_icons WHERE id IN (\(ids))")
        }
    }

    /// `https://example.com:8443` for any address on that site.
    static func origin(_ url: String) -> String? {
        guard let parts = URLComponents(string: url), let scheme = parts.scheme, let host = parts.host,
              !host.isEmpty else { return nil }
        return "\(scheme)://\(host)" + (parts.port.map { ":\($0)" } ?? "")
    }
}
