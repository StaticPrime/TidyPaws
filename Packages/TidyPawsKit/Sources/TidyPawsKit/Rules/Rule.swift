import Foundation

/// One entry in TidyPaws' rules: a kind of thing a tool may offer to remove, where it lives, and how it's removed.
/// Everything TidyPaws proposes comes from a rule or from the person's own choice. The rules ship in
/// `Resources/Rules/*.json`, which anyone can read and propose changes to; RULES.md says how to write one.
public struct Rule: Codable, Sendable, Equatable, Identifiable {
    public enum Removal: String, Codable, Sendable {
        /// Deleted straight away: only for what apps make again by themselves.
        case delete
        /// Moved to the Trash, from where it can be put back.
        case trash
        /// Deleted for good: only for what's already in a Trash, which the person threw away themselves.
        case erase
        /// Removed by the tool it belongs to, with that tool's own command (the rule's `command`), because only the
        /// tool knows how it keeps it. Nothing can be put back.
        case command
    }

    /// Where a matched item's name comes from, when the name on disk means nothing to people: a value in a property
    /// list inside it, such as an iPhone backup's `Info.plist` and its `Device Name`.
    public struct NameSource: Codable, Sendable, Equatable {
        /// The property list's path inside the matched item.
        public var file: String
        public var key: String

        public init(file: String, key: String) {
            self.file = file
            self.key = key
        }
    }

    /// What has to be true of a matched item before it's offered, beyond where it is: checked when scanning, and again
    /// just before it goes. Each is written in Swift (`RuleCondition.swift`), so a rule can only name one of these.
    public enum Condition: String, Codable, Sendable {
        /// A property list TidyPaws could read but macOS can't make sense of: whatever it was for has already lost it,
        /// and its app makes a new one. One TidyPaws can't read is never counted as broken.
        case brokenPropertyList
        /// A launch agent that names a program that's no longer on the Mac, so it can't start. One that names no
        /// program, or one on a drive that isn't connected, isn't counted.
        case missingProgram
    }

    /// Where else a rule's items are, found by looking rather than by path, for what can be kept anywhere. Each is
    /// written in Swift (`RuleSearch.swift`), so a rule can only name one of these. What it finds is checked again just
    /// before it goes, as a path is.
    public enum Search: String, Codable, Sendable {
        /// Xcode's build folders kept somewhere other than its usual place: in the folder Xcode's settings name instead,
        /// or in project folders, where `xcodebuild -derivedDataPath` and a project's own settings put them. Only a
        /// folder holding nothing but what Xcode makes, with the `info.plist` that names its project, is one.
        case xcodeBuildFolders
    }

    public enum Scope: String, Codable, Sendable {
        /// Each matched item goes, whole.
        case item
        /// What's in each matched folder goes; the folder stays, as its app may expect it.
        case contents
    }

    /// Lowercase words joined by hyphens, unique across all the rules.
    public var id: String
    public var tool: Tool
    /// What a person sees: "App caches".
    public var title: String
    /// What it is and what removing it does, in a sentence or two. Also the "What's this?" answer.
    public var description: String
    /// Where it lives: full paths starting with `~/`, `$TMPDIR/`, `$CACHEDIR/` or `/`, whose parts may hold `*` and `?`.
    public var paths: [String]
    /// Names (or patterns of names) of matched items to leave alone.
    public var exclude: [String]
    public var scope: Scope
    /// Only what hasn't changed for this many days.
    public var olderThanDays: Int?
    /// Apps make it again when they need it, so removing it loses nothing.
    public var regenerable: Bool
    /// Ticked to begin with. Only for what's regenerable.
    public var autoSelect: Bool
    /// Only an administrator may remove it: macOS asks for a password once for everything that needs it.
    public var needsAdmin: Bool
    public var removal: Removal
    /// Each matched item is named after the app it belongs to (its bundle ID), and that app has to quit first.
    public var ownerFromName: Bool
    /// Apps that have to quit first, by bundle ID.
    public var owners: [String]
    /// The app all of it belongs to, by bundle ID: it has to quit first, and its name and icon go with each item.
    public var app: String?
    /// Anything a reviewer of the rule should know.
    public var notes: String?
    /// The SF Symbol shown beside it in the window, such as `shippingbox.fill`.
    public var symbol: String?
    /// Where each matched item's name comes from, when not from its name on disk.
    public var nameFrom: NameSource?
    /// What each item is called before its own name, for tools that aren't apps: "npm", "Gradle · modules-2".
    public var label: String?
    /// The tool's own clean-up that finds and removes it, for rules whose removal is `command`. Its `paths` then say
    /// where the tool keeps it, for people reading the rule: the tool is asked what's there.
    public var command: OwnCleanup?
    /// What has to be true of each matched item, beyond where it is.
    public var condition: Condition?
    /// Where else its items are, found by looking.
    public var search: Search?

    public init(id: String, tool: Tool, title: String, description: String, paths: [String], exclude: [String] = [],
                scope: Scope = .item, olderThanDays: Int? = nil, regenerable: Bool = false, autoSelect: Bool = false,
                needsAdmin: Bool = false, removal: Removal = .trash, ownerFromName: Bool = false, owners: [String] = [],
                notes: String? = nil, symbol: String? = nil, nameFrom: NameSource? = nil, app: String? = nil,
                label: String? = nil, command: OwnCleanup? = nil, condition: Condition? = nil, search: Search? = nil) {
        self.id = id
        self.tool = tool
        self.title = title
        self.description = description
        self.paths = paths
        self.exclude = exclude
        self.scope = scope
        self.olderThanDays = olderThanDays
        self.regenerable = regenerable
        self.autoSelect = autoSelect
        self.needsAdmin = needsAdmin
        self.removal = removal
        self.ownerFromName = ownerFromName
        self.owners = owners
        self.notes = notes
        self.symbol = symbol
        self.nameFrom = nameFrom
        self.app = app
        self.label = label
        self.command = command
        self.condition = condition
        self.search = search
    }

    /// Everything but the id, tool, title, description and paths may be left out, and then takes the careful choice:
    /// not regenerable, not ticked, moved to the Trash.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(id: container.decode(String.self, forKey: .id),
                      tool: container.decode(Tool.self, forKey: .tool),
                      title: container.decode(String.self, forKey: .title),
                      description: container.decode(String.self, forKey: .description),
                      paths: container.decode([String].self, forKey: .paths),
                      exclude: container.decodeIfPresent([String].self, forKey: .exclude) ?? [],
                      scope: container.decodeIfPresent(Scope.self, forKey: .scope) ?? .item,
                      olderThanDays: container.decodeIfPresent(Int.self, forKey: .olderThanDays),
                      regenerable: container.decodeIfPresent(Bool.self, forKey: .regenerable) ?? false,
                      autoSelect: container.decodeIfPresent(Bool.self, forKey: .autoSelect) ?? false,
                      needsAdmin: container.decodeIfPresent(Bool.self, forKey: .needsAdmin) ?? false,
                      removal: container.decodeIfPresent(Removal.self, forKey: .removal) ?? .trash,
                      ownerFromName: container.decodeIfPresent(Bool.self, forKey: .ownerFromName) ?? false,
                      owners: container.decodeIfPresent([String].self, forKey: .owners) ?? [],
                      notes: container.decodeIfPresent(String.self, forKey: .notes),
                      symbol: container.decodeIfPresent(String.self, forKey: .symbol),
                      nameFrom: container.decodeIfPresent(NameSource.self, forKey: .nameFrom),
                      app: container.decodeIfPresent(String.self, forKey: .app),
                      label: container.decodeIfPresent(String.self, forKey: .label),
                      command: container.decodeIfPresent(OwnCleanup.self, forKey: .command),
                      condition: container.decodeIfPresent(Condition.self, forKey: .condition),
                      search: container.decodeIfPresent(Search.self, forKey: .search))
    }

    /// What a matched item is called, for the rule's `exclude` and its owner: what the last wildcard of the pattern it
    /// matched stands for. That's its own name, unless the pattern names something further in, as
    /// `~/Library/Containers/*/Data/Library/Caches` does, where it's the container's name: its app's bundle ID.
    public func name(of path: String, in environment: PathEnvironment) -> String {
        let parts = NeverTouch.canonical(path).split(separator: "/")
        for pattern in paths where PathPattern.matches(path: path, pattern: pattern, in: environment) {
            guard let full = environment.resolve(pattern) else { continue }
            let wanted = NeverTouch.canonical(full).split(separator: "/")
            if let last = wanted.lastIndex(where: { PathPattern.hasWildcards($0) }), last < parts.count {
                return String(parts[last])
            }
        }
        return (path as NSString).lastPathComponent
    }

    /// Whether a matched item's name is one the rule leaves alone.
    public func excludes(name: String) -> Bool {
        exclude.contains { PathPattern.matches(name, $0) }
    }

    /// The bundle ID of the app a matched item named after it belongs to, for rules whose items are: its name without
    /// `.plist`, and without the Mac's own identifier that per-Mac preferences add (`com.example.App.<UUID>.plist`).
    /// What's named after one of an app's helpers, as Electron's are (`com.example.App.helper.GPU`), is the app's.
    public func owner(of name: String) -> String? {
        guard ownerFromName else { return nil }
        var owner = name
        if owner.hasSuffix(".plist") {
            owner.removeLast(".plist".count)
            if let dot = owner.lastIndex(of: "."), Self.isMacIdentifier(owner[owner.index(after: dot)...]) {
                owner = String(owner[..<dot])
            }
        }
        if let helper = owner.range(of: ".helper", options: .caseInsensitive), helper.lowerBound > owner.startIndex,
           owner[helper.upperBound...].isEmpty || owner[helper.upperBound...].hasPrefix(".") {
            owner = String(owner[..<helper.lowerBound])
        }
        return RuleScanner.looksLikeBundleID(owner) ? owner : nil
    }

    /// A Mac's hardware UUID, or the 12 hex digits older macOS used, as per-Mac preferences end with.
    static func isMacIdentifier(_ part: Substring) -> Bool {
        let hex = CharacterSet(charactersIn: "0123456789abcdefABCDEF")
        if part.count == 12 { return part.unicodeScalars.allSatisfy(hex.contains) }
        return part.count == 36 && UUID(uuidString: String(part)) != nil
    }

    /// The moment before which something has to have last changed, for rules that only take what's old.
    public func cutoff(now: Date) -> Date? {
        olderThanDays.map { now.addingTimeInterval(-Double($0) * 24 * 60 * 60) }
    }
}
