import Foundation

/// What tidypaws-admin may remove with an administrator's permission. It's compiled into the admin tool, so neither a
/// rule nor a forged work order can add to it: every rule that needs an administrator has to stay inside it, and the
/// tests check that each does.
public enum AdminAllowList {
    public struct Entry: Sendable, Equatable {
        /// A full path, whose parts may hold `*` and `?`.
        public var pattern: String
        /// Names of matched items that are never removed.
        public var exclude: [String]
        public var scope: Rule.Scope
        /// Only what hasn't changed for at least this many days.
        public var minimumDays: Int?

        public init(_ pattern: String, exclude: [String] = [], scope: Rule.Scope, minimumDays: Int? = nil) {
            self.pattern = pattern
            self.exclude = exclude
            self.scope = scope
            self.minimumDays = minimumDays
        }
    }

    /// Caches and logs macOS keeps for every account. Apple's own caches stay, and logs only go once they're old.
    public static let entries: [Entry] = [
        Entry("/Library/Caches/*", exclude: ["com.apple.*", "ColorSync", "Desktop Pictures"], scope: .contents),
        Entry("/Library/Logs/*", exclude: ["DiagnosticReports", "CrashReporter"], scope: .contents, minimumDays: 30),
        Entry("/Library/Logs/DiagnosticReports/*", scope: .item, minimumDays: 30),
        Entry("/private/var/log/*.gz", scope: .item, minimumDays: 7),
        Entry("/private/var/log/*.bz2", scope: .item, minimumDays: 7),
        Entry("/private/var/log/asl/*.asl", scope: .item, minimumDays: 30),
    ]

    /// What uninstalling an app may remove for everyone, when it was installed that way: its support files, caches,
    /// settings, logs and launch jobs, and the helpers those start. Apple's own stay.
    public static let appEntries: [Entry] = [
        Entry("/Library/Application Support/*", exclude: ["Apple", "com.apple.*", "Apple *", "CrashReporter"], scope: .item),
        Entry("/Library/Caches/*", exclude: ["com.apple.*", "ColorSync", "Desktop Pictures"], scope: .item),
        Entry("/Library/Preferences/*.plist", exclude: ["com.apple.*", ".GlobalPreferences*"], scope: .item),
        Entry("/Library/Logs/*", exclude: ["DiagnosticReports", "CrashReporter", "com.apple.*"], scope: .item),
        Entry("/Library/Logs/DiagnosticReports/*", scope: .item),
        Entry("/Library/LaunchAgents/*.plist", exclude: ["com.apple.*"], scope: .item),
        Entry("/Library/LaunchDaemons/*.plist", exclude: ["com.apple.*"], scope: .item),
        Entry("/Library/PrivilegedHelperTools/*", exclude: ["com.apple.*"], scope: .item),
    ]

    /// Where launch daemons are, which the admin tool stops before their files go.
    static let daemons = "/Library/LaunchDaemons/*.plist"

    static let refusedReason = "TidyPaws’ admin tool doesn’t remove that."

    /// Why the admin tool won't carry out a request, if it won't.
    public static func problem(with request: Remover.Request, now: Date = Date()) -> String? {
        guard request.removal == .delete else { return refusedReason }
        // Admin paths are all full paths, so any environment reads them the same.
        let environment = PathEnvironment(home: "/var/empty", temporary: "/var/empty", cache: "/var/empty", user: 0)
        let name = (request.path as NSString).lastPathComponent
        let permitted = (entries + appEntries).contains { entry in
            guard entry.scope == request.scope,
                  PathPattern.matches(path: request.path, pattern: entry.pattern, in: environment),
                  !entry.exclude.contains(where: { PathPattern.matches(name, $0) }) else { return false }
            guard let days = entry.minimumDays else { return true }
            // Only what's old enough: the request has to say so, and no less than the entry does.
            guard let cutoff = request.cutoff else { return false }
            return cutoff <= now.addingTimeInterval(-Double(days) * 24 * 60 * 60 + 60)
        }
        return permitted ? nil : refusedReason
    }

    /// Whether a rule asks for nothing the admin tool won't do: each of its paths is one the list for clean-ups names,
    /// taken the same way, leaving out at least as much, and no younger. What only uninstalling may remove is never a
    /// rule's to offer.
    public static func covers(_ rule: Rule) -> Bool {
        guard rule.removal == .delete else { return false }
        return rule.paths.allSatisfy { pattern in
            entries.contains { entry in
                entry.pattern == pattern && entry.scope == rule.scope
                    && Set(entry.exclude).isSubset(of: Set(rule.exclude))
                    && (entry.minimumDays.map { (rule.olderThanDays ?? 0) >= $0 } ?? true)
            }
        }
    }
}

/// A batch of work for tidypaws-admin, which it's given as one argument when macOS has asked for an administrator's
/// password: removals, and commands it builds itself.
public struct AdminOrder: Codable, Sendable, Equatable {
    /// The person's home folder, which the never-touch list keeps as for any clean-up.
    public var home: String
    public var requests: [Remover.Request]
    /// Launch daemons to stop before their property lists go: each must be among the requests.
    public var stops: [String]
    /// Commands to run first, named, never spelled out: the admin tool builds each itself.
    public var commands: [AdminCommand]
    /// The person who asked, whose logins an item that starts for everyone is turned on or off in.
    public var user: UInt32?

    public init(home: String, requests: [Remover.Request], stops: [String] = [], commands: [AdminCommand] = [],
                user: UInt32? = nil) {
        self.home = home
        self.requests = requests
        self.stops = stops
        self.commands = commands
        self.user = user
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        home = try container.decode(String.self, forKey: .home)
        requests = try container.decode([Remover.Request].self, forKey: .requests)
        stops = try container.decodeIfPresent([String].self, forKey: .stops) ?? []
        commands = try container.decodeIfPresent([AdminCommand].self, forKey: .commands) ?? []
        user = try container.decodeIfPresent(UInt32.self, forKey: .user)
    }
}

/// Something only an administrator may do, by name. The admin tool works out the commands for it, so a forged work
/// order can't have it run anything else.
public enum AdminCommand: Codable, Sendable, Equatable, Hashable {
    /// A maintenance task that needs an administrator: flushing the DNS cache, or reindexing Spotlight.
    case maintenance(MaintenanceTask)
    /// Deletes the Time Machine snapshot with this stamp, as `2026-12-10-101500`.
    case deleteSnapshot(String)
    /// Turns off, turns on or removes what starts for everyone or with the Mac, found afresh at this path.
    case backgroundItem(BackgroundItemAction, path: String)
    /// Forgets the receipt of the package with this ID, once nothing it installed is left: never one of Apple's.
    case forgetPackage(String)
}

/// How one of an order's commands went.
public struct AdminCommandOutcome: Codable, Sendable, Equatable {
    public var command: AdminCommand
    public var succeeded: Bool
    /// Why it didn't, in words to show.
    public var message: String?

    public init(command: AdminCommand, succeeded: Bool, message: String? = nil) {
        self.command = command
        self.succeeded = succeeded
        self.message = message
    }
}

/// What tidypaws-admin says when it's done: how its commands went, then its removals.
public struct AdminAnswer: Codable, Sendable, Equatable {
    public var ran: [AdminCommandOutcome]
    public var removed: Remover.Outcome

    public init(ran: [AdminCommandOutcome] = [], removed: Remover.Outcome = Remover.Outcome()) {
        self.ran = ran
        self.removed = removed
    }
}

/// What tidypaws-admin does: each request is checked against its own allow-list and the never-touch list, then
/// removed as any other would be.
public enum AdminWork {
    /// Runs the order's commands, then its removals.
    public static func answer(_ order: AdminOrder, now: Date = Date(), runner: CommandRunner = .none) -> AdminAnswer {
        answer(order, now: now, runner: runner, library: "/Library")
    }

    /// The same, with `/Library`, the receipts and the startup disk somewhere else, for tests.
    static func answer(_ order: AdminOrder, now: Date, runner: CommandRunner, library: String,
                       receipts: String = PackageReceipts.folder, root: String = "") -> AdminAnswer {
        var answer = AdminAnswer()
        for command in order.commands {
            let (ran, removed) = run(command, order: order, now: now, runner: runner, library: library,
                                     receipts: receipts, root: root)
            answer.ran.append(ran)
            answer.removed.add(removed)
        }
        answer.removed.add(perform(order, now: now, runner: runner))
        return answer
    }

    public static func perform(_ order: AdminOrder, now: Date = Date(), runner: CommandRunner = .none) -> Remover.Outcome {
        let remover = Remover(neverTouch: NeverTouch(home: order.home))
        var outcome = Remover.Outcome()
        // A daemon is stopped only when its own property list is going, and only one this tool may remove.
        let going = Set(order.requests.filter { AdminAllowList.problem(with: $0, now: now) == nil }.map(\.path))
        let environment = PathEnvironment(home: "/var/empty", temporary: "/var/empty", cache: "/var/empty", user: 0)
        for daemon in order.stops where going.contains(daemon)
            && PathPattern.matches(path: daemon, pattern: AdminAllowList.daemons, in: environment) {
            _ = runner.run(ToolCommand(program: "/bin/launchctl", arguments: ["bootout", "system", daemon], timeout: 30))
        }
        for request in order.requests {
            if let reason = AdminAllowList.problem(with: request, now: now) {
                outcome.skipped.append(Skip(path: request.path, reason: reason))
                continue
            }
            outcome.add(remover.remove(request))
        }
        return outcome
    }

    static let notAdminReason = "That doesn’t need an administrator, so TidyPaws’ admin tool doesn’t do it."

    /// The steps for a command, worked out here from what it names; or why it won't be run.
    static func steps(for command: AdminCommand, order: AdminOrder, library: String = "/Library",
                      receipts: String = PackageReceipts.folder) -> Result<LaunchSteps, AdminRefusal> {
        func refused(_ message: String) -> Result<LaunchSteps, AdminRefusal> {
            .failure(AdminRefusal(cancelled: false, message: message))
        }
        switch command {
        case let .maintenance(task):
            guard task.needsAdmin else { return refused(notAdminReason) }
            let environment = PathEnvironment(home: "/var/empty", temporary: "/var/empty", cache: "/var/empty", user: 0)
            return .success(LaunchSteps(steps: task.commands(environment: environment).map { .init($0) },
                                        needsAdmin: true))
        case let .deleteSnapshot(stamp):
            guard LocalSnapshots.date(stamp) != nil else { return refused("That isn’t a Time Machine snapshot’s name.") }
            let snapshot = LocalSnapshot(name: "", stamp: stamp, date: Date())
            return .success(LaunchSteps(steps: LocalSnapshots.deleteCommands(for: [snapshot]).map { .init($0) },
                                        needsAdmin: true))
        case let .forgetPackage(id):
            guard PackageReceipts.receipt(id, folder: receipts) != nil else {
                return refused("macOS has no receipt TidyPaws may forget by that name.")
            }
            return .success(LaunchSteps(steps: [.init(PackageReceipts.forgetCommand(id))], needsAdmin: true))
        case let .backgroundItem(action, path):
            // Only someone who can log in has logins to turn things on or off in.
            guard let user = order.user, user >= 500, getpwuid(user) != nil else {
                return refused("It isn’t clear whose logins that’s for.")
            }
            // Found afresh on disk, among what starts for everyone or with the Mac: never an app's own, never the
            // person's own, which they change themselves.
            let items = BackgroundItems(home: order.home, library: library, apps: [], user: uid_t(user))
            switch items.plan(action, forItemAt: path) {
            case let .steps(steps) where steps.needsAdmin: return .success(steps)
            case .steps: return refused(notAdminReason)
            case .openLoginItemsSettings: return refused("It’s part of an app, and is changed in System Settings.")
            case let .unavailable(reason): return refused(reason)
            }
        }
    }

    /// Runs one command's steps, then removes for good what it says goes: an item that starts for everyone isn't any
    /// one person's to keep in their Trash.
    static func run(_ command: AdminCommand, order: AdminOrder, now: Date, runner: CommandRunner, library: String,
                    receipts: String = PackageReceipts.folder, root: String = "") -> (AdminCommandOutcome, Remover.Outcome) {
        let steps: LaunchSteps
        switch Self.steps(for: command, order: order, library: library, receipts: receipts) {
        case let .success(found): steps = found
        case let .failure(refusal): return (AdminCommandOutcome(command: command, succeeded: false, message: refusal.message),
                                            Remover.Outcome())
        }
        // A receipt is forgotten only once what its package installed is gone, looked at here, as root.
        if case let .forgetPackage(id) = command, let receipt = PackageReceipts.receipt(id, folder: receipts),
           let reason = PackageReceipts.reasonToKeep(receipt, listing: PackageReceipts.listing(id, runner: runner), root: root) {
            return (AdminCommandOutcome(command: command, succeeded: false, message: reason), Remover.Outcome())
        }
        // What would go is checked before anything is stopped, so nothing is left stopped that can't then go.
        let neverTouch = NeverTouch(home: order.home)
        for path in steps.trash {
            let request = Remover.Request(path: path, scope: .item, removal: .delete)
            if let reason = neverTouch.reason(for: path) ?? AdminAllowList.problem(with: request, now: now) {
                return (AdminCommandOutcome(command: command, succeeded: false,
                                            message: "\((path as NSString).lastPathComponent) can’t go: \(reason)"),
                        Remover.Outcome())
            }
        }
        for step in steps.steps {
            let outcome = runner.run(step.command)
            guard outcome.succeeded || step.mayFail else {
                let reason = outcome.timedOut ? "it took too long and was stopped" : outcome.lastLine ?? "it didn’t say why"
                return (AdminCommandOutcome(command: command, succeeded: false,
                                            message: "\(step.command.shown) didn’t finish: \(reason)."), Remover.Outcome())
            }
        }
        let going = AdminOrder(home: order.home, requests: steps.trash.map {
            Remover.Request(path: $0, scope: .item, removal: .delete)
        })
        let removed = perform(going, now: now, runner: runner)
        let message = removed.skipped.first.map { "\(($0.path as NSString).lastPathComponent) was left: \($0.reason)" }
        return (AdminCommandOutcome(command: command, succeeded: removed.skipped.isEmpty, message: message), removed)
    }
}

/// Why an administrator's clean-up didn't happen.
public struct AdminRefusal: Error, Sendable, Equatable {
    /// The person cancelled the password dialog.
    public var cancelled: Bool
    public var message: String

    public init(cancelled: Bool, message: String) {
        self.cancelled = cancelled
        self.message = message
    }

    public static let cancelledReason = "No administrator’s password was given, so it was left."
}
