import Foundation

/// One of Speed's maintenance tasks. Each fixes one kind of problem, so none is chosen to begin with: a task is only
/// marked Suggested when a check finds the problem it fixes. What each one runs is fixed here, by full path and with
/// fixed arguments, so nothing else can be run in its name.
public enum MaintenanceTask: String, Codable, Sendable, CaseIterable, Identifiable {
    case flushDNS = "flush-dns"
    case reindexSpotlight = "reindex-spotlight"
    case speedUpMail = "speed-up-mail"
    case clearQuickLook = "clear-quick-look"

    public var id: Self { self }

    public var title: String {
        switch self {
        case .flushDNS: "Flush DNS Cache"
        case .reindexSpotlight: "Reindex Spotlight"
        case .speedUpMail: "Speed Up Mail"
        case .clearQuickLook: "Clear Quick Look Thumbnails"
        }
    }

    /// When it helps, in a line or two.
    public var description: String {
        switch self {
        case .flushDNS:
            "Helps when websites won’t open or open an old copy, often after a network or website has moved. "
                + "Your Mac forgets the addresses it remembered and looks them up again."
        case .reindexSpotlight:
            "Helps when Spotlight is slow, or doesn’t find files you know are there. Your Mac builds its search "
                + "index again from the start."
        case .speedUpMail:
            "Helps when Mail is slow to search or to open mailboxes. Mail’s index of your messages is checked, "
                + "then tidied so it takes less room. Your messages aren’t changed."
        case .clearQuickLook:
            "Helps when previews and thumbnails show an old version of a file, or none at all. Your Mac makes "
                + "them again as you look at your files."
        }
    }

    /// What to know before running it.
    public var caution: String? {
        switch self {
        case .flushDNS: nil
        case .reindexSpotlight: "Reindexing takes hours, and Spotlight finds less until it’s done."
        case .speedUpMail: "Results vary: it makes the most difference when Mail’s index has grown large."
        case .clearQuickLook: nil
        }
    }

    public var symbol: String {
        switch self {
        case .flushDNS: "network"
        case .reindexSpotlight: "magnifyingglass"
        case .speedUpMail: "envelope"
        case .clearQuickLook: "eye"
        }
    }

    /// Only an administrator may flush the system's DNS cache or erase Spotlight's index, so those go to the admin
    /// tool; the others change only the person's own things.
    public var needsAdmin: Bool {
        switch self {
        case .flushDNS, .reindexSpotlight: true
        case .speedUpMail, .clearQuickLook: false
        }
    }

    /// Mail's index is in a folder macOS keeps from apps without Full Disk Access.
    public var needsFullDiskAccess: Bool { self == .speedUpMail }

    /// The app that has to be quit first, by bundle ID: Mail's index can't be tidied while Mail has it open.
    public var mustQuit: String? { self == .speedUpMail ? MaintenanceTask.mailBundleID : nil }

    static let mailBundleID = "com.apple.mail"
    /// Mail's own program, which is what's looked for among those running.
    public static let mailProgram = "/System/Applications/Mail.app/Contents/MacOS/Mail"

    // MARK: Suggesting

    /// Whether a check found the problem this task fixes. DNS, Mail and Quick Look have no check that can tell, so
    /// they're never suggested: people choose them when they see the problem themselves.
    public func suggested(_ check: MaintenanceCheck) -> Bool {
        switch self {
        case .reindexSpotlight: check.spotlightIsSlow
        case .flushDNS, .speedUpMail, .clearQuickLook: false
        }
    }

    /// What's worth saying about running it now, given what the check saw.
    public func notes(_ check: MaintenanceCheck) -> [String] {
        switch self {
        case .flushDNS where check.vpnConnected:
            ["A VPN is connected. If sites still won’t open afterwards, the VPN’s own settings may be the cause."]
        case .speedUpMail where check.mailIsOpen:
            ["Mail is open. Quit Mail first, as its index can’t be tidied while Mail is using it."]
        default:
            []
        }
    }

    // MARK: Commands

    /// What it runs, in order. Speed Up Mail's commands name the index they work on, so they're found in the home
    /// folder `environment` names, and there are none when Mail's index isn't there or can't be seen.
    public func commands(environment: PathEnvironment) -> [ToolCommand] {
        switch self {
        case .flushDNS:
            [ToolCommand(program: "/usr/bin/dscacheutil", arguments: ["-flushcache"], timeout: 30),
             ToolCommand(program: "/usr/bin/killall", arguments: ["-HUP", "mDNSResponder"], timeout: 30)]
        case .reindexSpotlight:
            // mdutil only starts the work, which Spotlight then does on its own for hours.
            [ToolCommand(program: "/usr/bin/mdutil", arguments: ["-E", "/"], timeout: 120)]
        case .speedUpMail:
            Self.mailIndex(environment: environment).map(Self.mailCommands) ?? []
        case .clearQuickLook:
            [ToolCommand(program: "/usr/bin/qlmanage", arguments: ["-r", "cache"], timeout: 60)]
        }
    }

    /// Checking comes first, so a damaged index is never rewritten: VACUUM copies what it can read, and a damaged
    /// file can read as less than it holds. `-init /dev/null` keeps a person's own sqlite3 settings from changing
    /// what the check prints.
    static func mailCommands(index: String) -> [ToolCommand] {
        let start = ["-batch", "-init", "/dev/null", index]
        return [ToolCommand(program: sqlite, arguments: start + ["PRAGMA integrity_check;"], timeout: 600),
                ToolCommand(program: sqlite, arguments: start + ["VACUUM;"], timeout: 1800)]
    }

    static let sqlite = "/usr/bin/sqlite3"

    /// Mail's index of messages: `~/Library/Mail/V*/MailData/Envelope Index`. When an upgrade has left an older
    /// version's folder behind, the newest is the one Mail uses.
    public static func mailIndex(environment: PathEnvironment) -> String? {
        var unreadable: [String] = []
        let found = PathPattern.expand("~/Library/Mail/V*/MailData/Envelope Index", in: environment,
                                       unreadable: &unreadable)
        return found.filter { Int(mailVersion(of: $0).dropFirst()) != nil }.max { a, b in
            mailVersion(of: a).compare(mailVersion(of: b), options: .numeric) == .orderedAscending
        }
    }

    /// The `V10` in `~/Library/Mail/V10/MailData/Envelope Index`.
    private static func mailVersion(of index: String) -> String {
        let parts = index.split(separator: "/")
        return parts.count >= 3 ? String(parts[parts.count - 3]) : ""
    }

    // MARK: Left out

    /// What other cleaners offer that TidyPaws leaves out on purpose, with why, for the "Why isn’t … here?" note.
    public static let leftOut: [LeftOutTask] = [
        LeftOutTask(id: "free-up-ram", title: "Free Up RAM",
                    reason: "macOS already uses memory well, and the purge command only pretends the disk cache is "
                        + "cold. Apps get slower afterwards while it fills again, not faster."),
        LeftOutTask(id: "purgeable-space", title: "Free Up Purgeable Space",
                    reason: "macOS manages purgeable space itself and frees it as soon as anything needs the room. "
                        + "There’s no way for an app to ask for it sooner."),
        LeftOutTask(id: "maintenance-scripts", title: "Run Maintenance Scripts",
                    reason: "The periodic scripts were removed in macOS 15. What they did, macOS now does by itself."),
        LeftOutTask(id: "repair-permissions", title: "Repair Disk Permissions",
                    reason: "Apple stopped recommending it years ago, since macOS protects its own files. Resetting "
                        + "home folder permissions has locked people out of their own files."),
        LeftOutTask(id: "rebuild-launch-services", title: "Rebuild Launch Services",
                    reason: "Rebuilding it stops System Settings from opening until you restart, which is a lot "
                        + "to ask for what it fixes."),
        LeftOutTask(id: "font-caches", title: "Reset Font Caches",
                    reason: "It only helps when fonts are really damaged, which is rare, and it needs a restart "
                        + "afterwards."),
    ]
}

/// Something TidyPaws leaves out on purpose, and why.
public struct LeftOutTask: Codable, Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String
    public var reason: String

    public init(id: String, title: String, reason: String) {
        self.id = id
        self.title = title
        self.reason = reason
    }
}

/// What the checks behind Speed's suggestions saw. Each is measured elsewhere and handed in, so the decisions here
/// can be tested with any values.
public struct MaintenanceCheck: Codable, Sendable, Equatable {
    /// How long each test search of Spotlight took, in seconds.
    public var spotlightSearches: [TimeInterval]
    public var vpnConnected: Bool
    public var mailIsOpen: Bool

    /// A search that takes longer than this means the index is struggling.
    public static let slowSearch: TimeInterval = 3

    public init(spotlightSearches: [TimeInterval] = [], vpnConnected: Bool = false, mailIsOpen: Bool = false) {
        self.spotlightSearches = spotlightSearches
        self.vpnConnected = vpnConnected
        self.mailIsOpen = mailIsOpen
    }

    /// Two searches, both slow: one slow search can be the disk waking up, two in a row is the index.
    public var spotlightIsSlow: Bool {
        spotlightSearches.count >= 2 && spotlightSearches.allSatisfy { $0 > Self.slowSearch }
    }

    /// Times `count` searches of Spotlight's index for a name nothing has, in the home folder, so the time is the
    /// index's alone. A search that fails, as when Spotlight is turned off, ends the timing early. `clock` gives
    /// seconds; tests give their own.
    public static func timeSpotlight(runner: CommandRunner, home: String, count: Int = 2,
                                     clock: @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime })
        -> [TimeInterval] {
        let search = ToolCommand(program: "/usr/bin/mdfind",
                                 arguments: ["-count", "-onlyin", home, "kMDItemFSName == 'TidyPaws-search-check-*'"],
                                 timeout: 30)
        var times: [TimeInterval] = []
        for _ in 0..<count {
            let start = clock()
            let outcome = runner.run(search)
            // A search that ran out of time was slow by any measure.
            guard outcome.succeeded || outcome.timedOut else { break }
            times.append(outcome.timedOut ? search.timeout : clock() - start)
        }
        return times
    }
}

/// How running a maintenance task went.
public struct MaintenanceOutcome: Codable, Sendable, Equatable {
    public enum Status: String, Codable, Sendable {
        /// It ran, and every command succeeded.
        case done
        /// A command failed, and what was left undone is said.
        case failed
        /// It needs an administrator: the admin tool is to run `adminCommands`.
        case needsAdmin
        /// It couldn't start, as when Mail is open or its index can't be found.
        case notRun
    }

    public var task: MaintenanceTask
    public var status: Status
    /// What happened, in words to show.
    public var message: String
    /// For a task that needs an administrator, what the admin tool is to run, in order.
    public var adminCommands: [ToolCommand]

    public init(task: MaintenanceTask, status: Status, message: String, adminCommands: [ToolCommand] = []) {
        self.task = task
        self.status = status
        self.message = message
        self.adminCommands = adminCommands
    }
}

public enum Maintenance {
    /// Runs `task` as the person through `runner`. A task that needs an administrator isn't run here: its commands
    /// come back for the admin tool. `mailIsOpen` is asked before Mail's index is checked and again before it's
    /// tidied, in case Mail was opened in between.
    public static func run(_ task: MaintenanceTask, runner: CommandRunner,
                           environment: PathEnvironment = .current(),
                           mailIsOpen: @Sendable () -> Bool = { ProcessReader.isRunning(MaintenanceTask.mailProgram) })
        -> MaintenanceOutcome {
        if task.needsAdmin {
            return MaintenanceOutcome(task: task, status: .needsAdmin,
                                      message: "macOS asks for an administrator’s password to do this.",
                                      adminCommands: task.commands(environment: environment))
        }
        switch task {
        case .speedUpMail:
            return speedUpMail(runner: runner, environment: environment, mailIsOpen: mailIsOpen)
        default:
            for command in task.commands(environment: environment) {
                let outcome = runner.run(command)
                guard outcome.succeeded else { return failure(task, command, outcome) }
            }
            return MaintenanceOutcome(task: task, status: .done, message: doneMessage(task))
        }
    }

    static let quitMail = "Quit Mail first, as its index can’t be tidied while Mail is using it."

    private static func speedUpMail(runner: CommandRunner, environment: PathEnvironment,
                                    mailIsOpen: @Sendable () -> Bool) -> MaintenanceOutcome {
        let task = MaintenanceTask.speedUpMail
        guard !mailIsOpen() else { return MaintenanceOutcome(task: task, status: .notRun, message: quitMail) }
        guard let index = MaintenanceTask.mailIndex(environment: environment) else {
            let mail = environment.home + "/Library/Mail"
            let message = Access.blocked([mail]).isEmpty
                ? "Mail’s index wasn’t found. Open Mail once so it can make one."
                : "TidyPaws needs Full Disk Access to reach Mail’s index."
            return MaintenanceOutcome(task: task, status: .notRun, message: message)
        }
        let commands = MaintenanceTask.mailCommands(index: index)
        let check = runner.run(commands[0])
        guard check.succeeded else { return failure(task, commands[0], check) }
        guard check.output.trimmingCharacters(in: .whitespacesAndNewlines) == "ok" else {
            return MaintenanceOutcome(task: task, status: .failed,
                                      message: "Mail’s index didn’t pass its check, so it was left as it is. "
                                          + "Mail can rebuild it: hold Option and choose Mailbox ▸ Rebuild.")
        }
        guard !mailIsOpen() else { return MaintenanceOutcome(task: task, status: .notRun, message: quitMail) }
        let tidy = runner.run(commands[1])
        guard tidy.succeeded else { return failure(task, commands[1], tidy) }
        return MaintenanceOutcome(task: task, status: .done, message: doneMessage(task))
    }

    /// What to say when a task has run.
    public static func doneMessage(_ task: MaintenanceTask) -> String {
        switch task {
        case .flushDNS: "Your Mac will look up websites’ addresses afresh."
        case .reindexSpotlight: "Spotlight is building its index again. This takes hours."
        case .speedUpMail: "Mail’s index was checked and tidied."
        case .clearQuickLook: "Thumbnails will be made again as you look at your files."
        }
    }

    private static func failure(_ task: MaintenanceTask, _ command: ToolCommand,
                                _ outcome: CommandOutcome) -> MaintenanceOutcome {
        let reason = outcome.timedOut ? "it took too long and was stopped" : outcome.lastLine ?? "it didn’t say why"
        return MaintenanceOutcome(task: task, status: .failed, message: "\(command.shown) didn’t finish: \(reason).")
    }
}
