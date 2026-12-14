import Foundation

/// All of TidyPaws' rules, checked before any is used. If one file can't be read, or one rule breaks the rules for
/// rules, none are used: TidyPaws then removes nothing rather than guess.
public struct RuleBook: Sendable {
    public let rules: [Rule]

    public struct Problem: Error, LocalizedError, Sendable, Equatable {
        public let reason: String

        public init(_ reason: String) { self.reason = reason }

        public var errorDescription: String? {
            "TidyPaws’ cleaning rules couldn’t be read, so it won’t remove anything until it’s reinstalled (\(reason))."
        }
    }

    public init(rules: [Rule], environment: PathEnvironment, neverTouch: NeverTouch) throws {
        try Self.check(rules, environment: environment, neverTouch: neverTouch)
        self.rules = rules
    }

    /// The rules TidyPaws ships with.
    public static func bundled(environment: PathEnvironment, neverTouch: NeverTouch) throws -> RuleBook {
        guard let folder = Bundle.module.url(forResource: "Rules", withExtension: nil) else {
            throw Problem("the rules folder is missing")
        }
        return try load(folder: folder, environment: environment, neverTouch: neverTouch)
    }

    /// Every `.json` file in `folder`, each holding `{ "rules": [ … ] }`.
    public static func load(folder: URL, environment: PathEnvironment, neverTouch: NeverTouch) throws -> RuleBook {
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".json") }.sorted()
        } catch {
            throw Problem("the rules folder couldn’t be read")
        }
        guard !names.isEmpty else { throw Problem("there are no rules") }
        var rules: [Rule] = []
        for name in names {
            struct File: Decodable { var rules: [Rule] }
            do {
                let data = try Data(contentsOf: folder.appendingPathComponent(name))
                rules += try JSONDecoder().decode(File.self, from: data).rules
            } catch {
                throw Problem("\(name) isn’t valid: \(error)")
            }
        }
        return try RuleBook(rules: rules, environment: environment, neverTouch: neverTouch)
    }

    public func rules(for tool: Tool) -> [Rule] { rules.filter { $0.tool == tool } }

    public func rule(_ id: String) -> Rule? { rules.first { $0.id == id } }

    /// The folders a tool's rules look in: where to check that TidyPaws may look.
    public func places(for tool: Tool, in environment: PathEnvironment) -> [String] {
        let starts = rules(for: tool).flatMap { $0.paths.compactMap { PathPattern.fixedStart(of: $0, in: environment) } }
        return Array(Set(starts)).sorted()
    }

    /// Whether a pattern names only what's directly in a Trash: the person's own (`~/.Trash/*`) or theirs on a drive
    /// (`…/.Trashes/$UID/*`).
    static func isInTrash(_ pattern: String, environment: PathEnvironment) -> Bool {
        guard let full = environment.resolve(pattern) else { return false }
        let parts = full.split(separator: "/").map(String.init)
        guard parts.count >= 3 else { return false }
        if full.hasPrefix(environment.home + "/.Trash/") {
            return parts.count == environment.home.split(separator: "/").count + 2
        }
        return parts[parts.count - 3] == ".Trashes" && parts[parts.count - 2] == String(environment.user)
    }

    /// The rules for rules.
    static func check(_ rules: [Rule], environment: PathEnvironment, neverTouch: NeverTouch) throws {
        var seen: Set<String> = []
        let allowedID = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-")
        for rule in rules {
            let name = "rule “\(rule.id)”"
            guard !rule.id.isEmpty, rule.id.unicodeScalars.allSatisfy(allowedID.contains) else {
                throw Problem("\(name) needs an id of lowercase words and hyphens")
            }
            guard seen.insert(rule.id).inserted else { throw Problem("\(name) is there twice") }
            guard !rule.title.isEmpty, !rule.description.isEmpty else { throw Problem("\(name) needs a title and a description") }
            guard !rule.paths.isEmpty else { throw Problem("\(name) has no paths") }
            // Whatever isn't made again by its app goes to the Trash, and is never ticked to begin with.
            if rule.autoSelect, !rule.regenerable { throw Problem("\(name) is ticked to begin with but isn’t regenerable") }
            if rule.removal == .delete, !rule.regenerable { throw Problem("\(name) deletes what isn’t regenerable") }
            // A tool's own clean-up: the tool finds what's there and removes it, so the rule says nothing about either.
            if (rule.removal == .command) != (rule.command != nil) {
                throw Problem("\(name) needs both a command and the command removal, or neither")
            }
            if rule.removal == .command {
                if rule.scope != .item { throw Problem("\(name) runs a command for what’s in a folder") }
                if !rule.exclude.isEmpty || rule.olderThanDays != nil || rule.nameFrom != nil || rule.ownerFromName {
                    throw Problem("\(name) has settings its command doesn’t use")
                }
            }
            // Erasing is for the Trash only, and what's there is the person's own, so never ticked to begin with.
            if rule.removal == .erase {
                if rule.autoSelect { throw Problem("\(name) ticks what it erases to begin with") }
                if rule.scope != .item { throw Problem("\(name) erases what’s in a folder, rather than naming it with /*") }
                for pattern in rule.paths where !Self.isInTrash(pattern, environment: environment) {
                    throw Problem("\(name) erases what isn’t in a Trash: \(pattern)")
                }
            }
            // A condition is judged of each item as a whole.
            if rule.condition != nil, rule.scope != .item || rule.removal == .command {
                throw Problem("\(name) has a condition, so it has to take whole items")
            }
            // What a search finds is checked as a whole, and is the person's own to remove.
            if rule.search != nil, rule.scope != .item || rule.removal == .command || rule.needsAdmin {
                throw Problem("\(name) searches, so it has to take whole items, without a command or an administrator")
            }
            if let days = rule.olderThanDays, days < 1 { throw Problem("\(name) has an age under a day") }
            // What needs an administrator goes through tidypaws-admin, which removes only what its own list names.
            if rule.needsAdmin, !AdminAllowList.covers(rule) {
                throw Problem("\(name) needs an administrator for something tidypaws-admin won’t remove")
            }
            // The Trash takes whole items: a folder's contents are named with /* instead, so each can be put back.
            if rule.removal == .trash, rule.scope == .contents {
                throw Problem("\(name) moves what’s in a folder to the Trash, rather than naming it with /*")
            }
            for pattern in rule.paths {
                guard let fixed = PathPattern.fixedStart(of: pattern, in: environment) else {
                    throw Problem("\(name) has a path that doesn’t start with ~/, $TMPDIR/, $CACHEDIR/ or /: \(pattern)")
                }
                guard !pattern.contains("/../"), !pattern.contains("/./"), !pattern.hasSuffix("/..") else {
                    throw Problem("\(name) has a path that steps outside itself: \(pattern)")
                }
                if neverTouch.protectsEverything(in: fixed) {
                    throw Problem("\(name) reaches somewhere TidyPaws never touches: \(pattern)")
                }
                // A folder TidyPaws keeps may only be emptied through a pattern that names what's in it.
                if let full = environment.resolve(pattern), !PathPattern.hasWildcards(full),
                   neverTouch.reason(for: NeverTouch.canonical(full)) != nil {
                    throw Problem("\(name) names a folder TidyPaws keeps: \(pattern)")
                }
            }
        }
    }
}
