import Foundation

/// The folders rule paths start from: the person's home folder (`~`), and the temporary and cache folders macOS keeps
/// for them (`$TMPDIR`, `$CACHEDIR`). `$UID` in a path is their user number, as in a drive's `.Trashes/$UID`.
public struct PathEnvironment: Sendable, Equatable {
    public var home: String
    public var temporary: String
    public var cache: String
    public var user: uid_t

    public init(home: String, temporary: String, cache: String, user: uid_t = getuid()) {
        self.home = NeverTouch.canonical(home)
        self.temporary = NeverTouch.canonical(temporary)
        self.cache = NeverTouch.canonical(cache)
        self.user = user
    }

    /// This person's folders.
    public static func current() -> PathEnvironment {
        let home = NSHomeDirectory()
        return PathEnvironment(home: home,
                               temporary: darwinFolder(_CS_DARWIN_USER_TEMP_DIR) ?? NSTemporaryDirectory(),
                               cache: darwinFolder(_CS_DARWIN_USER_CACHE_DIR) ?? home + "/Library/Caches")
    }

    /// One of the folders in `/var/folders` macOS keeps for this person.
    private static func darwinFolder(_ name: Int32) -> String? {
        let length = confstr(name, nil, 0)
        guard length > 0 else { return nil }
        var buffer = [CChar](repeating: 0, count: length)
        guard confstr(name, &buffer, length) > 0 else { return nil }
        let path = String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
        return realpath(path, nil).map { resolved in
            defer { free(resolved) }
            return String(cString: resolved)
        } ?? path
    }

    /// The temporary and cache folders themselves, which never go.
    public var folders: [String] { [temporary, cache] }

    /// `pattern` with its starting folder and `$UID` filled in; nil if it doesn't start with a folder TidyPaws knows.
    public func resolve(_ pattern: String) -> String? {
        let pattern = pattern.replacingOccurrences(of: "$UID", with: String(user))
        let starts = [("~/", home), ("$TMPDIR/", temporary), ("$CACHEDIR/", cache)]
        for (start, folder) in starts where pattern.hasPrefix(start) {
            return folder + "/" + pattern.dropFirst(start.count)
        }
        return pattern.hasPrefix("/") ? pattern : nil
    }
}

/// The paths in rules: full paths whose parts may hold `*` and `?`, as in the shell. A `*` never matches a name that
/// starts with a dot, unless the pattern's part does too.
public enum PathPattern {
    /// Everything on disk `pattern` names. Nothing is reached through a link. `unreadable` collects the folders that
    /// couldn't be looked in, which usually means TidyPaws needs Full Disk Access.
    public static func expand(_ pattern: String, in environment: PathEnvironment, unreadable: inout [String]) -> [String] {
        guard let full = environment.resolve(pattern) else { return [] }
        let parts = full.split(separator: "/").map(String.init)
        var found = ["/"]
        for part in parts {
            var next: [String] = []
            for base in found {
                let prefix = base == "/" ? "/" : base + "/"
                if hasWildcards(part) {
                    guard let names = try? FileManager.default.contentsOfDirectory(atPath: base) else {
                        if exists(base) { unreadable.append(base) }
                        continue
                    }
                    for name in names.sorted() where matches(name, part) {
                        let path = prefix + name
                        if isPlainItem(path) { next.append(path) }
                    }
                } else {
                    let path = prefix + part
                    if isPlainItem(path) { next.append(path) }
                }
            }
            found = next
            if found.isEmpty { break }
        }
        return found.filter { $0 != "/" }.map(NeverTouch.canonical)
    }

    /// A name that stands only for itself in a pattern: no wildcard, slash or variable, and not `.` or `..`.
    public static func isPlainName(_ name: String) -> Bool {
        !name.isEmpty && name != "." && name != ".." && !name.contains("/") && !name.contains("$") && !name.contains("\\")
            && !hasWildcards(name)
    }

    public static func hasWildcards(_ part: some StringProtocol) -> Bool {
        part.contains("*") || part.contains("?") || part.contains("[")
    }

    /// Whether a name matches one part of a pattern.
    public static func matches(_ name: String, _ pattern: String) -> Bool {
        fnmatch(pattern, name, FNM_PERIOD) == 0
    }

    /// Whether `path` is one that `pattern` names, part for part.
    public static func matches(path: String, pattern: String, in environment: PathEnvironment) -> Bool {
        guard let full = environment.resolve(pattern) else { return false }
        let wanted = NeverTouch.canonical(full).split(separator: "/")
        let parts = NeverTouch.canonical(path).split(separator: "/")
        guard wanted.count == parts.count else { return false }
        return zip(parts, wanted).allSatisfy { part, wanted in
            hasWildcards(wanted) ? matches(String(part), String(wanted)) : part == wanted
        }
    }

    /// The part of a pattern before its first wildcard, filled in.
    public static func fixedStart(of pattern: String, in environment: PathEnvironment) -> String? {
        guard let full = environment.resolve(pattern) else { return nil }
        let parts = full.split(separator: "/").prefix { !hasWildcards($0) }
        return NeverTouch.canonical("/" + parts.joined(separator: "/"))
    }

    /// There, and not a link: rules never reach anything through one.
    private static func isPlainItem(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0 && info.st_mode & S_IFMT != S_IFLNK
    }

    private static func exists(_ path: String) -> Bool {
        var info = stat()
        return lstat(path, &info) == 0
    }
}
