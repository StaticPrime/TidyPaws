import Foundation

/// What macOS lets TidyPaws look at.
public struct AccessState: Codable, Sendable, Equatable {
    /// Full Disk Access: whether TidyPaws can see everything it cleans.
    public var fullDiskAccess: Bool
    /// Folders TidyPaws' tools look in that macOS keeps it out of.
    public var blocked: [String]

    public init(fullDiskAccess: Bool = false, blocked: [String] = []) {
        self.fullDiskAccess = fullDiskAccess
        self.blocked = blocked
    }
}

public enum Access {
    /// Whether macOS lets this program read everything: only then can it open files macOS keeps from apps. Anyone may
    /// read these by their permissions, so only that stands in the way. Any one opening is enough, as not every Mac has
    /// every one of them.
    public static func hasFullDiskAccess(home: String = NSHomeDirectory()) -> Bool {
        ["/Library/Application Support/com.apple.TCC/TCC.db", "/Library/Preferences/com.apple.TimeMachine.plist",
         home + "/Library/Safari/Bookmarks.plist"].contains { path in
            let descriptor = open(path, O_RDONLY)
            if descriptor >= 0 { close(descriptor) }
            return descriptor >= 0
        }
    }

    /// The folders among `folders` that are there but can't be looked in. With macOS 27.3 people can give Full Disk
    /// Access to chosen folders only, so each place a tool looks is tried, rather than trusting one answer for all.
    public static func blocked(_ folders: [String]) -> [String] {
        folders.filter { folder in
            guard let directory = opendir(folder) else { return errno == EPERM || errno == EACCES }
            closedir(directory)
            return false
        }
    }

    /// How things stand for every tool.
    public static func check(book: RuleBook, environment: PathEnvironment) -> AccessState {
        let places = Tool.allCases.flatMap { book.places(for: $0, in: environment) }
        return AccessState(fullDiskAccess: hasFullDiskAccess(home: environment.home),
                           blocked: blocked(Array(Set(places)).sorted()))
    }
}
