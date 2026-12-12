import Foundation

extension Rule.Condition {
    /// Whether it's true of what's at `path`. Whatever TidyPaws can't read, or can't be sure of, counts as not true, so
    /// it's left alone.
    public func holds(at path: String) -> Bool {
        switch self {
        case .brokenPropertyList:
            guard let data = Self.contents(of: path), !data.isEmpty else { return false }
            return (try? PropertyListSerialization.propertyList(from: data, format: nil)) == nil
        case .missingProgram:
            guard let data = Self.contents(of: path),
                  let job = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  let program = Self.program(of: job) else { return false }
            return Self.isMissing(program)
        }
    }

    /// The most a property list is read: preferences and launch agents are far smaller.
    static let largest: Int64 = 8 * 1024 * 1024

    /// What's in a plain file on the Mac itself, not followed through a link and never downloaded from the cloud.
    static func contents(of path: String) -> Data? {
        guard let item = Walker.Item.at(path), item.kind == .file, !item.isDataless, item.allocated <= largest else {
            return nil
        }
        let descriptor = open(path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        return try? handle.read(upToCount: Int(largest))
    }

    /// The program a launch job starts, as launchd reads it: `Program`, or else the first of `ProgramArguments`.
    static func program(of job: [String: Any]) -> String? {
        if let program = job["Program"] as? String { return program }
        return (job["ProgramArguments"] as? [Any])?.first as? String
    }

    /// Whether a program's full path names nothing: not when the path isn't full, or is on a drive that isn't
    /// connected, or when what's on the way to it can't be looked into.
    static func isMissing(_ program: String) -> Bool {
        guard program.hasPrefix("/"), !program.contains("/../") else { return false }
        let parts = program.split(separator: "/")
        if parts.first == "Volumes" {
            guard parts.count > 2 else { return false }
            var info = stat()
            guard lstat("/Volumes/" + parts[1], &info) == 0 else { return false }
        }
        var info = stat()
        return lstat(program, &info) != 0 && errno == ENOENT
    }
}
