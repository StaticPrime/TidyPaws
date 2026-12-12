import Foundation
import Testing
@testable import TidyPawsKit

/// A stand-in for the programs Speed runs: it answers each command as told and remembers what it was asked to run.
final class ScriptedRunner: @unchecked Sendable {
    private let lock = NSLock()
    private var ran: [ToolCommand] = []
    private let answer: @Sendable (ToolCommand) -> CommandOutcome

    init(_ answer: @escaping @Sendable (ToolCommand) -> CommandOutcome = { _ in CommandOutcome(status: 0) }) {
        self.answer = answer
    }

    var runner: CommandRunner {
        CommandRunner { [self] command in
            lock.withLock { ran.append(command) }
            return answer(command)
        }
    }

    var commands: [ToolCommand] { lock.withLock { ran } }
}

/// Answers each time it's asked with the next of its answers, then keeps giving the last.
final class Answers: @unchecked Sendable {
    private let lock = NSLock()
    private var answers: [Bool]

    init(_ answers: [Bool]) {
        self.answers = answers
    }

    func next() -> Bool {
        lock.withLock { answers.count > 1 ? answers.removeFirst() : answers.first ?? false }
    }
}

@Suite("Speed's maintenance tasks")
struct MaintenanceTests {
    @Test("Each task runs fixed programs by their full paths, and only DNS and Spotlight need an administrator")
    func commands() throws {
        let fixture = try Fixture()
        let environment = fixture.environment
        #expect(MaintenanceTask.flushDNS.commands(environment: environment).map { [$0.program] + $0.arguments }
            == [["/usr/bin/dscacheutil", "-flushcache"], ["/usr/bin/killall", "-HUP", "mDNSResponder"]])
        #expect(MaintenanceTask.reindexSpotlight.commands(environment: environment).map { [$0.program] + $0.arguments }
            == [["/usr/bin/mdutil", "-E", "/"]])
        #expect(MaintenanceTask.clearQuickLook.commands(environment: environment).map { [$0.program] + $0.arguments }
            == [["/usr/bin/qlmanage", "-r", "cache"]])
        #expect(MaintenanceTask.allCases.filter(\.needsAdmin) == [.flushDNS, .reindexSpotlight])
        #expect(MaintenanceTask.speedUpMail.mustQuit == "com.apple.mail" && MaintenanceTask.speedUpMail.needsFullDiskAccess)
        try fixture.file("Library/Mail/V10/MailData/Envelope Index")
        for task in MaintenanceTask.allCases {
            #expect(!task.title.isEmpty && !task.description.isEmpty && !task.description.contains("'"))
            let commands = task.commands(environment: environment)
            #expect(!commands.isEmpty)
            for command in commands {
                #expect(command.program.hasPrefix("/usr/bin/") && command.timeout > 0)
                #expect(!["sh", "bash", "zsh", "sudo"].contains((command.program as NSString).lastPathComponent))
            }
        }
    }

    @Test("Reindex Spotlight is suggested only when two test searches both take over 3 seconds")
    func spotlightSuggestion() {
        #expect(MaintenanceTask.reindexSpotlight.suggested(MaintenanceCheck(spotlightSearches: [3.5, 4.2])))
        #expect(!MaintenanceTask.reindexSpotlight.suggested(MaintenanceCheck(spotlightSearches: [3.5])))
        #expect(!MaintenanceTask.reindexSpotlight.suggested(MaintenanceCheck(spotlightSearches: [3.5, 0.4])))
        #expect(!MaintenanceTask.reindexSpotlight.suggested(MaintenanceCheck(spotlightSearches: [3, 3])))
        #expect(!MaintenanceTask.reindexSpotlight.suggested(MaintenanceCheck()))
        // Nothing else has a check that can find its problem, so nothing else is ever suggested.
        let slow = MaintenanceCheck(spotlightSearches: [9, 9], vpnConnected: true, mailIsOpen: true)
        #expect(MaintenanceTask.allCases.filter { $0.suggested(slow) } == [.reindexSpotlight])
    }

    @Test("Spotlight's searches are timed through the runner, and a failing search ends the timing")
    func spotlightTiming() {
        final class Clock: @unchecked Sendable {
            var now: TimeInterval = 0
            let lock = NSLock()
            func tick() -> TimeInterval { lock.withLock { now += 4; return now } }
        }
        let clock = Clock()
        let tool = ScriptedRunner { _ in CommandOutcome(status: 0, output: "0\n") }
        let times = MaintenanceCheck.timeSpotlight(runner: tool.runner, home: "/Users/someone",
                                                   clock: { clock.tick() })
        #expect(times == [4, 4])
        #expect(tool.commands.count == 2 && tool.commands.allSatisfy { $0.program == "/usr/bin/mdfind" })
        #expect(tool.commands[0].arguments.contains("/Users/someone"))
        #expect(MaintenanceTask.reindexSpotlight.suggested(MaintenanceCheck(spotlightSearches: times)))

        let off = ScriptedRunner { _ in CommandOutcome(status: 1, output: "Spotlight is disabled.") }
        #expect(MaintenanceCheck.timeSpotlight(runner: off.runner, home: "/Users/someone").isEmpty)
        let stuck = ScriptedRunner { _ in CommandOutcome(status: 15, timedOut: true) }
        #expect(MaintenanceCheck.timeSpotlight(runner: stuck.runner, home: "/Users/someone") == [30, 30])
    }

    @Test("Notes mention a connected VPN and an open Mail")
    func notes() {
        #expect(MaintenanceTask.flushDNS.notes(MaintenanceCheck()).isEmpty)
        #expect(MaintenanceTask.flushDNS.notes(MaintenanceCheck(vpnConnected: true)).first?.contains("VPN") == true)
        #expect(MaintenanceTask.speedUpMail.notes(MaintenanceCheck(mailIsOpen: true)).first?.contains("Quit Mail") == true)
        #expect(MaintenanceTask.reindexSpotlight.caution?.contains("hours") == true)
    }

    @Test("A task that needs an administrator isn't run: its commands come back for the admin tool")
    func adminTasks() throws {
        let fixture = try Fixture()
        let tool = ScriptedRunner()
        for task in [MaintenanceTask.flushDNS, .reindexSpotlight] {
            let outcome = Maintenance.run(task, runner: tool.runner, environment: fixture.environment)
            #expect(outcome.status == .needsAdmin)
            #expect(outcome.adminCommands == task.commands(environment: fixture.environment))
        }
        #expect(tool.commands.isEmpty)
    }

    @Test("Clearing Quick Look's thumbnails runs qlmanage, and says what went wrong when it fails")
    func quickLook() throws {
        let fixture = try Fixture()
        let tool = ScriptedRunner()
        let done = Maintenance.run(.clearQuickLook, runner: tool.runner, environment: fixture.environment)
        #expect(done.status == .done && done.adminCommands.isEmpty)
        #expect(tool.commands.map(\.arguments) == [["-r", "cache"]])

        let failing = ScriptedRunner { _ in CommandOutcome(status: 1, output: "Starting…\nThe cache is busy.\n") }
        let failed = Maintenance.run(.clearQuickLook, runner: failing.runner, environment: fixture.environment)
        #expect(failed.status == .failed && failed.message.contains("The cache is busy."))
    }

    @Test("Speed Up Mail checks the newest index, then tidies it, only while Mail is quit")
    func mail() throws {
        let fixture = try Fixture()
        try fixture.file("Library/Mail/V9/MailData/Envelope Index")
        let index = try fixture.file("Library/Mail/V10/MailData/Envelope Index")
        try fixture.file("Library/Mail/V2/MailData/Envelope Index")
        #expect(MaintenanceTask.mailIndex(environment: fixture.environment) == index)

        let tool = ScriptedRunner { command in
            CommandOutcome(status: 0, output: command.arguments.last == "PRAGMA integrity_check;" ? "ok\n" : "")
        }
        let done = Maintenance.run(.speedUpMail, runner: tool.runner, environment: fixture.environment,
                                   mailIsOpen: { false })
        #expect(done.status == .done)
        #expect(tool.commands.map(\.program) == ["/usr/bin/sqlite3", "/usr/bin/sqlite3"])
        #expect(tool.commands.map { $0.arguments.last } == ["PRAGMA integrity_check;", "VACUUM;"])
        #expect(tool.commands.allSatisfy { $0.arguments.contains(index) && $0.arguments.starts(with: ["-batch", "-init", "/dev/null"]) })

        // With Mail open, nothing runs.
        let open = ScriptedRunner()
        let refused = Maintenance.run(.speedUpMail, runner: open.runner, environment: fixture.environment,
                                      mailIsOpen: { true })
        #expect(refused.status == .notRun && refused.message.contains("Quit Mail") && open.commands.isEmpty)

        // Opened while the index was being checked: it isn't tidied.
        let answers = Answers([false, true])
        let opened = ScriptedRunner { _ in CommandOutcome(status: 0, output: "ok\n") }
        let stopped = Maintenance.run(.speedUpMail, runner: opened.runner, environment: fixture.environment,
                                      mailIsOpen: { answers.next() })
        #expect(stopped.status == .notRun && opened.commands.count == 1)
    }

    @Test("A damaged Mail index is left alone, and a missing one is said to be missing")
    func damagedMail() throws {
        let fixture = try Fixture()
        let missing = Maintenance.run(.speedUpMail, runner: ScriptedRunner().runner, environment: fixture.environment,
                                      mailIsOpen: { false })
        #expect(missing.status == .notRun && missing.message.contains("wasn’t found"))

        try fixture.file("Library/Mail/V10/MailData/Envelope Index")
        let damaged = ScriptedRunner { _ in
            CommandOutcome(status: 0, output: "*** in database main ***\nPage 42 is never used\n")
        }
        let outcome = Maintenance.run(.speedUpMail, runner: damaged.runner, environment: fixture.environment,
                                      mailIsOpen: { false })
        #expect(outcome.status == .failed && outcome.message.contains("didn’t pass"))
        #expect(damaged.commands.count == 1)

        let broken = ScriptedRunner { _ in CommandOutcome(status: 1, output: "Error: database is locked\n") }
        let locked = Maintenance.run(.speedUpMail, runner: broken.runner, environment: fixture.environment,
                                     mailIsOpen: { false })
        #expect(locked.status == .failed && locked.message.contains("database is locked") && broken.commands.count == 1)
    }

    @Test("What's left out on purpose says why")
    func leftOut() {
        let ids = MaintenanceTask.leftOut.map(\.id)
        #expect(ids == ["free-up-ram", "purgeable-space", "maintenance-scripts", "repair-permissions",
                        "rebuild-launch-services", "font-caches"])
        #expect(MaintenanceTask.leftOut.allSatisfy { !$0.title.isEmpty && $0.reason.count > 40 && !$0.reason.contains("'") })
    }
}

@Suite("Time Machine's local snapshots")
struct LocalSnapshotTests {
    static let sample = """
        Snapshots for disk /:
        com.apple.TimeMachine.2026-12-10-101500.local
        com.apple.os.update-182F06D70C9D02A9A9077E3BC880E61BFCEE97BDF8F6804B657B29E28EBBCDF0
        com.apple.TimeMachine.2026-12-09-221502.local
        com.apple.TimeMachine.2026-13-01-000000.local
        com.apple.TimeMachine.2026-12-10-101500.local
        com.apple.TimeMachine.2026-12-10-1015.local
        com.apple.os.update-MSUPrepareUpdate

        """

    private let utc = TimeZone(identifier: "UTC")!

    private func date(_ text: String) -> Date { try! Date(text + "Z", strategy: .iso8601) }

    @Test("Time Machine's snapshots are read with their dates, oldest first, and macOS's own are passed over")
    func parse() {
        let snapshots = LocalSnapshots.parse(Self.sample, timeZone: utc)
        #expect(snapshots.map(\.stamp) == ["2026-12-09-221502", "2026-12-10-101500"])
        #expect(snapshots.map(\.date) == [date("2026-12-09T22:15:02"), date("2026-12-10T10:15:00")])
        #expect(snapshots[1].name == "com.apple.TimeMachine.2026-12-10-101500.local")
        #expect(LocalSnapshots.parse("No snapshots for disk /\n").isEmpty)
    }

    @Test("Listing runs tmutil, and says nothing when tmutil fails")
    func list() {
        let tool = ScriptedRunner { _ in CommandOutcome(status: 0, output: Self.sample) }
        #expect(LocalSnapshots.list(runner: tool.runner, timeZone: utc)?.count == 2)
        #expect(tool.commands == [ToolCommand(program: "/usr/bin/tmutil", arguments: ["listlocalsnapshots", "/"],
                                              timeout: 60)])
        let failing = ScriptedRunner { _ in CommandOutcome(status: 1, output: "Failed.") }
        #expect(LocalSnapshots.list(runner: failing.runner) == nil)
    }

    @Test("Deleting takes one command a snapshot, by its stamp, and thinning asks for bytes at urgency 4")
    func commands() {
        let snapshots = LocalSnapshots.parse(Self.sample, timeZone: utc)
        let forged = LocalSnapshot(name: "x", stamp: "-all", date: Date())
        let deletes = LocalSnapshots.deleteCommands(for: snapshots + [forged, snapshots[0]])
        #expect(deletes.map(\.arguments) == [["deletelocalsnapshots", "2026-12-09-221502"],
                                             ["deletelocalsnapshots", "2026-12-10-101500"]])
        #expect(deletes.allSatisfy { $0.program == "/usr/bin/tmutil" })
        #expect(LocalSnapshots.thinCommand(freeing: 20_000_000_000).arguments
            == ["thinlocalsnapshots", "/", "20000000000", "4"])
        #expect(LocalSnapshots.thinCommand(freeing: -5).arguments[2] == "0")
    }
}

@Suite("Login and background items")
struct BackgroundItemTests {
    /// A pretend Mac's /Library, Applications and home folder, with something in each place items are kept.
    struct Places {
        let fixture: Fixture
        let library: String
        let applications: String

        init() throws {
            fixture = try Fixture()
            library = fixture.root + "/Library"
            applications = fixture.root + "/Applications"
        }

        func plist(_ path: String, _ contents: [String: Any]) throws {
            try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent,
                                                    withIntermediateDirectories: true)
            #expect((contents as NSDictionary).write(toFile: path, atomically: true))
        }

        @discardableResult
        func app(_ name: String, id: String, in folder: String? = nil) throws -> String {
            let path = (folder ?? applications) + "/\(name).app"
            try plist(path + "/Contents/Info.plist", ["CFBundleIdentifier": id, "CFBundleExecutable": name])
            try fixture.file(path + "/Contents/MacOS/\(name)")
            return path
        }

        func items(_ apps: [BackgroundItems.App]? = nil) -> BackgroundItems {
            BackgroundItems(home: fixture.home, library: library,
                            apps: apps ?? BackgroundItems.apps(in: [applications]), user: 501)
        }
    }

    static let printDisabled = """
        disabled services = {
        \t\t"com.example.agent" => disabled
        \t\t"com.example.on" => enabled
        \t\t"ABCDE12345.com.example.app.LoginHelper" => enabled
        \t\t"com.example.old" => true
        \t\t"com.example.older" => false
        \t\t"com.example.odd" => maybe
        \t}

        """

    @Test("What launchctl print-disabled prints is read in its new and old forms")
    func disabled() {
        let states = BackgroundItems.parseDisabled(Self.printDisabled)
        #expect(states == ["com.example.agent": true, "com.example.on": false,
                           "ABCDE12345.com.example.app.LoginHelper": false, "com.example.old": true,
                           "com.example.older": false])
        #expect(BackgroundItems.state(of: "com.example.app.LoginHelper", in: states) == false)
        #expect(BackgroundItems.state(of: "example.app.LoginHelper", in: states) == nil)
        #expect(BackgroundItems.parseDisabled("").isEmpty)
    }

    @Test("Items are found in every place they're kept, with their scope, program and state")
    func inventory() throws {
        let places = try Places()
        let app = try places.app("Example", id: "com.example.app")
        let helperApp = app + "/Contents/Library/LoginItems/Example Helper.app"
        try places.plist(helperApp + "/Contents/Info.plist", ["CFBundleIdentifier": "com.example.app.LoginHelper",
                                                              "CFBundleExecutable": "Example Helper"])
        try places.fixture.file(helperApp + "/Contents/MacOS/Example Helper")
        try places.plist(app + "/Contents/Library/LaunchAgents/com.example.app.agent.plist",
                         ["Label": "com.example.app.agent", "BundleProgram": "Contents/MacOS/Example"])
        let program = try places.fixture.file("bin/agent")
        let agents = places.fixture.home + "/Library/LaunchAgents"
        try places.plist(agents + "/com.example.agent.plist", ["Label": "com.example.agent", "ProgramArguments": [program]])
        try places.plist(agents + "/com.example.gone.plist", ["Label": "com.example.gone", "Program": "/nowhere/gone"])
        try places.plist(agents + "/com.example.off.plist", ["Label": "com.example.off", "Program": program, "Disabled": true])
        try places.plist(agents + "/com.example.on.plist", ["Label": "com.example.on", "Program": program, "Disabled": true])
        try places.plist(places.library + "/LaunchAgents/com.other.everyone.plist",
                         ["Label": "com.other.everyone", "ProgramArguments": ["/usr/bin/true"]])
        let helper = try places.fixture.file(places.library + "/PrivilegedHelperTools/com.example.app.helper")
        let daemonPlist = places.library + "/LaunchDaemons/com.example.app.helper.plist"
        try places.plist(daemonPlist, ["Label": "com.example.app.helper", "Program": helper])
        // A daemon whose program climbs out of the helper tools' folder doesn't take what it names with it.
        try places.plist(places.library + "/LaunchDaemons/com.sly.plist",
                         ["Label": "com.sly", "Program": places.library + "/PrivilegedHelperTools/../LaunchAgents/x"])
        let orphan = try places.fixture.file(places.library + "/PrivilegedHelperTools/com.gone.helper")
        // A daemon only root may read still owns the helper tool named after it.
        let vpnHelper = try places.fixture.file(places.library + "/PrivilegedHelperTools/com.vpn.helper")
        let locked = places.library + "/LaunchDaemons/com.vpn.helper.plist"
        try places.plist(locked, ["Label": "com.vpn.helper"])
        #expect(chmod(locked, 0) == 0)

        let user = BackgroundItems.parseDisabled(Self.printDisabled)
        let system = BackgroundItems.parseDisabled(#""com.example.app.helper" => disabled"#)
        let items = places.items().inventory(userDisabled: user, systemDisabled: system)
        func item(_ label: String) -> BackgroundItem? { items.first { $0.label == label } }

        #expect(items.count == 11)
        #expect(item("com.sly")?.helperTool == nil)
        // Only something it found itself is acted on, and a helper tool is only ever one inside its folder.
        if case let .steps(steps) = places.items().plan(.remove, forItemAt: daemonPlist) {
            #expect(steps.trash == [daemonPlist, helper] && steps.needsAdmin)
        } else {
            Issue.record("The daemon it found can be removed")
        }
        #expect(places.items().plan(.remove, forItemAt: places.library + "/LaunchDaemons/forged.plist")
            == .unavailable("It’s no longer there."))
        #expect(places.items().helperTool(places.library + "/PrivilegedHelperTools/../LaunchDaemons") == nil)
        #expect(places.items().helperTool(places.library + "/PrivilegedHelperTools/..") == nil)
        #expect(places.items().helperTool(places.library + "/PrivilegedHelperTools/missing") == nil)
        let vpn = try #require(item("com.vpn.helper"))
        #expect(vpn.kind == .launchDaemon && vpn.helperTool == vpnHelper && vpn.program == nil && vpn.programExists == nil)
        #expect(item("com.example.agent")?.scope == .user && item("com.example.agent")?.program == program)
        #expect(item("com.example.agent")?.programExists == true && item("com.example.agent")?.isDisabled == true)
        #expect(item("com.example.gone")?.programExists == false && item("com.example.gone")?.isDisabled == false)
        // The property list's own Disabled holds unless launchctl has been told otherwise.
        #expect(item("com.example.off")?.isDisabled == true && item("com.example.on")?.isDisabled == false)
        #expect(item("com.other.everyone")?.scope == .everyone && item("com.other.everyone")?.kind == .launchAgent)
        let daemon = try #require(item("com.example.app.helper"))
        #expect(daemon.scope == .systemDaemon && daemon.kind == .launchDaemon && daemon.helperTool == helper)
        #expect(daemon.isDisabled == true && daemon.owner?.bundleID == "com.example.app")
        let left = try #require(item("com.gone.helper"))
        #expect(left.kind == .helperTool && left.path == orphan && left.owner == nil && left.isDisabled == nil)
        let login = try #require(item("com.example.app.LoginHelper"))
        #expect(login.kind == .loginItem && login.scope == .insideApp && login.path == helperApp)
        #expect(login.programExists == true && login.isDisabled == false && login.owner?.path == app)
        let inside = try #require(item("com.example.app.agent"))
        #expect(inside.scope == .insideApp && inside.program == app + "/Contents/MacOS/Example")
        #expect(inside.isDisabled == nil && inside.owner?.name == "Example")
    }

    @Test("An item's owner is the app its program is in, the app it names, the app its label starts with, or its developer's only app")
    func owners() throws {
        let places = try Places()
        let editor = try places.app("Editor", id: "com.vendor.Editor")
        try places.app("Viewer", id: "org.maker.viewer")
        try places.app("Writer", id: "org.maker.writer")
        try places.app("Mail", id: "com.apple.mail", in: places.applications + "/Utilities")
        let items = places.items()
        #expect(items.apps.map(\.bundleID).sorted() == ["com.apple.mail", "com.vendor.Editor", "org.maker.viewer",
                                                         "org.maker.writer"])
        func owner(_ label: String, program: String? = nil, associated: [String] = []) -> String? {
            items.owner(label: label, program: program, associated: associated)?.name
        }
        #expect(owner("com.unknown.agent", program: editor + "/Contents/Library/Helpers/x.app/Contents/MacOS/x") == "Editor")
        #expect(owner("com.unknown.agent", associated: ["org.maker.writer"]) == "Writer")
        #expect(owner("org.maker.viewer.updater") == "Viewer")
        #expect(owner("ABCDE12345.org.maker.writer.helper") == "Writer")
        #expect(owner("com.vendor.updater") == "Editor")
        // Two apps from one developer: which one it's for can't be told.
        #expect(owner("org.maker.updater") == nil)
        #expect(owner("com.apple.something") == nil)
        #expect(owner("com.nobody.agent") == nil)
    }

    @Test("Turn Off, Turn On and Remove use launchctl in the item's own domain; /Library items need an administrator")
    func plans() throws {
        let places = try Places()
        let items = places.items([])
        let agent = BackgroundItem(label: "com.example.agent", kind: .launchAgent, scope: .user,
                                   path: places.fixture.home + "/Library/LaunchAgents/com.example.agent.plist")
        guard case let .steps(off) = items.plan(.turnOff, for: agent),
              case let .steps(on) = items.plan(.turnOn, for: agent),
              case let .steps(remove) = items.plan(.remove, for: agent) else {
            Issue.record("A person's own agent can be changed")
            return
        }
        #expect(off.commands.map(\.arguments) == [["bootout", "gui/501/com.example.agent"],
                                                  ["disable", "gui/501/com.example.agent"]])
        #expect(off.steps.map(\.mayFail) == [true, false] && !off.needsAdmin && off.trash.isEmpty)
        #expect(on.commands.map(\.arguments) == [["enable", "gui/501/com.example.agent"],
                                                 ["bootstrap", "gui/501", agent.path]])
        #expect(remove.commands.map(\.arguments) == [["bootout", "gui/501/com.example.agent"]])
        #expect(remove.trash == [agent.path] && !remove.needsAdmin)
        #expect((off.commands + on.commands + remove.commands).allSatisfy { $0.program == "/bin/launchctl" })

        let daemon = BackgroundItem(label: "com.example.helper", kind: .launchDaemon, scope: .systemDaemon,
                                    path: "/Library/LaunchDaemons/com.example.helper.plist",
                                    helperTool: "/Library/PrivilegedHelperTools/com.example.helper")
        guard case let .steps(gone) = items.plan(.remove, for: daemon),
              case let .steps(stopped) = items.plan(.turnOff, for: daemon) else {
            Issue.record("A daemon can be changed")
            return
        }
        #expect(gone.trash == [daemon.path, "/Library/PrivilegedHelperTools/com.example.helper"] && gone.needsAdmin)
        #expect(stopped.commands.map(\.arguments) == [["bootout", "system/com.example.helper"],
                                                      ["disable", "system/com.example.helper"]])
        let everyone = BackgroundItem(label: "com.example.all", kind: .launchAgent, scope: .everyone,
                                      path: "/Library/LaunchAgents/com.example.all.plist")
        if case let .steps(steps) = items.plan(.turnOff, for: everyone) {
            #expect(steps.needsAdmin && steps.commands[1].arguments == ["disable", "gui/501/com.example.all"])
        } else {
            Issue.record("An agent for everyone can be turned off")
        }
    }

    @Test("Items inside an app are never edited, and a left-behind helper tool can only be removed")
    func untouchable() {
        let items = BackgroundItems(home: "/Users/someone", apps: [], user: 501)
        let inside = BackgroundItem(label: "com.example.app.LoginHelper", kind: .loginItem, scope: .insideApp,
                                    path: "/Applications/Example.app/Contents/Library/LoginItems/Helper.app")
        for action in BackgroundItemAction.allCases {
            #expect(items.plan(action, for: inside) == .openLoginItemsSettings)
        }
        let helper = BackgroundItem(label: "com.gone.helper", kind: .helperTool, scope: .systemDaemon,
                                    path: "/Library/PrivilegedHelperTools/com.gone.helper")
        #expect(items.plan(.remove, for: helper) == .steps(LaunchSteps(steps: [], trash: [helper.path], needsAdmin: true)))
        if case .unavailable = items.plan(.turnOff, for: helper) {} else { Issue.record("Nothing to turn off") }
        for label in ["", "../x", "gui/0/x", "-x", "a\nb"] {
            let odd = BackgroundItem(label: label, kind: .launchAgent, scope: .user, path: "/Users/someone/x.plist")
            if case .unavailable = items.plan(.turnOff, for: odd) {} else { Issue.record("\(label) was accepted") }
        }
    }

    @Test("Finding items asks launchctl only what's turned off, and nothing anywhere resets macOS's record")
    func readOnly() throws {
        let places = try Places()
        try places.app("Example", id: "com.example.app")
        try places.plist(places.fixture.home + "/Library/LaunchAgents/com.example.agent.plist",
                         ["Label": "com.example.agent", "Program": "/usr/bin/true"])
        let tool = ScriptedRunner { command in
            CommandOutcome(status: 0, output: command.arguments == ["print-disabled", "gui/501"] ? Self.printDisabled : "")
        }
        let items = places.items()
        let found = items.inventory(runner: tool.runner)
        #expect(tool.commands.map(\.arguments) == [["print-disabled", "gui/501"], ["print-disabled", "system"]])
        #expect(found.first { $0.label == "com.example.agent" }?.isDisabled == true)

        var everything = tool.commands
        for item in found {
            for action in BackgroundItemAction.allCases {
                if case let .steps(steps) = items.plan(action, for: item) { everything += steps.commands }
            }
        }
        everything += MaintenanceTask.allCases.flatMap { $0.commands(environment: places.fixture.environment) }
        everything += LocalSnapshots.deleteCommands(for: LocalSnapshots.parse(LocalSnapshotTests.sample))
        everything += [LocalSnapshots.listCommand, LocalSnapshots.thinCommand(freeing: 1)]
        #expect(!everything.isEmpty)
        #expect(everything.allSatisfy { !$0.program.contains("sfltool") && !$0.arguments.contains("resetbtm") })
    }
}
