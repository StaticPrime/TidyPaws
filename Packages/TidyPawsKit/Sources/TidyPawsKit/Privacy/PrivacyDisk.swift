import Foundation

/// How Privacy looks at the disk: by `lstat`, never following a link, so a link planted where a browser keeps its files
/// can't lead anywhere else.
enum PrivacyDisk {
    /// The files SQLite keeps beside a database, which go with it.
    static let companions = ["-journal", "-wal", "-shm"]

    static func isFolder(_ path: String) -> Bool { Walker.Item.at(path)?.kind == .folder }

    static func isFile(_ path: String) -> Bool { Walker.Item.at(path)?.kind == .file }

    /// The names in a folder, sorted, without following links: nothing when it isn't a folder.
    static func names(in folder: String) -> [String] {
        guard isFolder(folder) else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted()
    }

    /// A database and whichever of its `-journal`, `-wal` and `-shm` files are there; nothing when it isn't a file.
    static func database(_ path: String) -> [String] {
        guard isFile(path) else { return [] }
        return [path] + companions.map { path + $0 }.filter(isFile)
    }

    /// What deleting these would free, and how many files they hold, counting each file once.
    static func measure(_ paths: [String]) -> SpaceTally {
        var tally = SpaceTally()
        for path in paths {
            Walker().walk(path) { item in
                if item.kind != .folder { tally.add(item) }
                return .goOn
            }
        }
        return tally
    }

    /// Reads a small file the browser keeps, such as Local State or prefs.js: never a link, and never more than 64 MB.
    static func contents(_ path: String) -> Data? {
        guard let item = Walker.Item.at(path), item.kind == .file, item.allocated < 64 << 20 else { return nil }
        return FileManager.default.contents(atPath: path)
    }

    static func json(_ path: String) -> [String: Any]? {
        contents(path).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    static func propertyList(_ path: String) -> [String: Any]? {
        contents(path).flatMap { try? PropertyListSerialization.propertyList(from: $0, format: nil) as? [String: Any] }
    }

    /// A folder's name that can't lead anywhere else: not empty, no slash, not `.` or `..`.
    static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("\0")
    }

    /// Whether the program with this process ID is still running. One that belongs to someone else counts.
    static func isAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        return kill(pid, 0) == 0 || errno == EPERM
    }
}
