import Foundation
import Testing
@testable import TidyPawsKit

@Suite("What Speed asks the admin tool to do, and what it shows")
struct SpeedWorkTests {
    static let user = UInt32(getuid())

    @Test("The admin tool runs a maintenance task only when it needs an administrator, by the task's own commands")
    func maintenance() {
        let script = ScriptedRunner()
        let order = AdminOrder(home: "/Users/pug", requests: [],
                               commands: [.maintenance(.flushDNS), .maintenance(.clearQuickLook),
                                          .maintenance(.reindexSpotlight)])
        let answer = AdminWork.answer(order, runner: script.runner)
        #expect(answer.ran.map(\.succeeded) == [true, false, true])
        #expect(answer.ran[1].message == AdminWork.notAdminReason)
        #expect(script.commands.map(\.shown) == ["dscacheutil -flushcache", "killall -HUP mDNSResponder", "mdutil -E /"])

        // A command that fails stops the task there, and says why.
        let failing = ScriptedRunner { _ in CommandOutcome(status: 1, output: "No permission\n") }
        let failed = AdminWork.answer(AdminOrder(home: "/Users/pug", requests: [], commands: [.maintenance(.flushDNS)]),
                                      runner: failing.runner)
        #expect(failed.ran.first?.succeeded == false)
        #expect(failed.ran.first?.message == "dscacheutil -flushcache didn’t finish: No permission.")
        #expect(failing.commands.count == 1)
    }

    @Test("A snapshot is deleted by its stamp alone, and anything that isn't a stamp is never handed to tmutil")
    func snapshots() {
        let script = ScriptedRunner()
        let order = AdminOrder(home: "/Users/pug", requests: [], commands: [
            .deleteSnapshot("2026-12-10-101500"), .deleteSnapshot("2026-12-10-101500; rm -rf /"),
            .deleteSnapshot("-all"), .deleteSnapshot("2026-13-40-999999"),
        ])
        let answer = AdminWork.answer(order, runner: script.runner)
        #expect(answer.ran.map(\.succeeded) == [true, false, false, false])
        #expect(script.commands.map(\.arguments) == [["deletelocalsnapshots", "2026-12-10-101500"]])
        #expect(script.commands.allSatisfy { $0.program == "/usr/bin/tmutil" })
    }

    @Test("A background item is found afresh among what starts for everyone, and only that is changed")
    func backgroundItems() throws {
        let places = try BackgroundItemTests.Places()
        let everyone = places.library + "/LaunchAgents/com.example.all.plist"
        try places.plist(everyone, ["Label": "com.example.all", "ProgramArguments": ["/usr/local/bin/all"]])
        let daemon = places.library + "/LaunchDaemons/com.example.helper.plist"
        try places.plist(daemon, ["Label": "com.example.helper", "Program": places.library
                                    + "/PrivilegedHelperTools/com.example.helper"])
        try places.fixture.file(places.library + "/PrivilegedHelperTools/com.example.helper")
        let own = places.fixture.home + "/Library/LaunchAgents/com.example.mine.plist"
        try places.plist(own, ["Label": "com.example.mine", "Program": "/usr/local/bin/mine"])

        let script = ScriptedRunner()
        func answer(_ commands: [AdminCommand], user: UInt32? = Self.user) -> AdminAnswer {
            AdminWork.answer(AdminOrder(home: places.fixture.home, requests: [], commands: commands, user: user),
                             now: Date(), runner: script.runner, library: places.library)
        }
        let off = answer([.backgroundItem(.turnOff, path: everyone)])
        #expect(off.ran.first?.succeeded == true)
        #expect(script.commands.map(\.arguments) == [["bootout", "gui/\(Self.user)/com.example.all"],
                                                     ["disable", "gui/\(Self.user)/com.example.all"]])

        // The person's own items are theirs to change, an item that isn't there can't be, and without knowing whose
        // logins it's for nothing is turned on or off.
        let refused = answer([.backgroundItem(.turnOff, path: own),
                              .backgroundItem(.turnOff, path: places.library + "/LaunchAgents/gone.plist")])
        #expect(refused.ran.map(\.message) == [AdminWork.notAdminReason, "It’s no longer there."])
        #expect(answer([.backgroundItem(.turnOff, path: everyone)], user: nil).ran.first?.succeeded == false)
        #expect(answer([.backgroundItem(.turnOff, path: everyone)], user: 0).ran.first?.succeeded == false)
        #expect(script.commands.count == 2)

        // Its files may go only where the admin tool's own list allows, which a pretend Library isn't: that's found
        // before anything is stopped, so nothing is left stopped that can't then go.
        let removed = answer([.backgroundItem(.remove, path: daemon)])
        #expect(script.commands.count == 2)
        #expect(removed.ran.first?.succeeded == false)
        #expect(removed.ran.first?.message == "com.example.helper.plist can’t go: \(AdminAllowList.refusedReason)")
        #expect(FileManager.default.fileExists(atPath: daemon))
    }

    @Test("An order from an older TidyPaws, with no commands, still reads")
    func olderOrder() throws {
        let json = #"{"home":"/Users/pug","requests":[]}"#
        let order = try JSONDecoder().decode(AdminOrder.self, from: Data(json.utf8))
        #expect(order.commands.isEmpty && order.user == nil && order.stops.isEmpty)
        let round = try JSONDecoder().decode(AdminOrder.self, from: JSONEncoder().encode(
            AdminOrder(home: "/Users/pug", requests: [], commands: [.backgroundItem(.remove, path: "/x"),
                                                                    .deleteSnapshot("2026-12-10-101500")], user: 501)))
        #expect(round.commands == [.backgroundItem(.remove, path: "/x"), .deleteSnapshot("2026-12-10-101500")])
    }

    @Test("Heavy apps add up their helpers, leave macOS's own parts and TidyPaws out, and come most memory first")
    func heavyApps() {
        let snapshot = ProcessSnapshot(processes: [
            ProcessUsage(pid: 10, name: "Helper (Renderer)", path: "/Applications/Browser.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper",
                         app: "/Applications/Browser.app", memory: 300, cpuTime: 1, cpu: 0.5),
            ProcessUsage(pid: 11, name: "Browser", path: "/Applications/Browser.app/Contents/MacOS/Browser",
                         app: "/Applications/Browser.app", memory: 200, cpuTime: 1, cpu: 0.25),
            ProcessUsage(pid: 20, name: "Notes", path: "/Applications/Notes.app/Contents/MacOS/Notes",
                         app: "/Applications/Notes.app", memory: 400, cpuTime: 1),
            ProcessUsage(pid: 30, name: "Dock", path: "/System/Library/CoreServices/Dock.app/Contents/MacOS/Dock",
                         app: "/System/Library/CoreServices/Dock.app", memory: 900, cpuTime: 1),
            ProcessUsage(pid: 40, name: "zsh", path: "/bin/zsh", memory: 999, cpuTime: 1),
            ProcessUsage(pid: 50, name: "TidyPaws", path: "/Applications/TidyPaws.app/Contents/MacOS/TidyPaws",
                         app: "/Applications/TidyPaws.app", memory: 800, cpuTime: 1),
        ], readAt: Date())
        let apps = HeavyApp.group(snapshot, leaving: ["/Applications/TidyPaws.app"])
        #expect(apps.map(\.name) == ["Browser", "Notes"])
        #expect(apps[0].pids == [11, 10] && apps[0].memory == 500 && apps[0].cpu == 0.75)
        #expect(apps[1].cpu == nil)
    }

    @Test("Speed leaves out macOS's own items, and suggests from what the check saw")
    func shown() {
        let items = [
            BackgroundItem(label: "com.apple.something", kind: .launchDaemon, scope: .systemDaemon, path: "/a"),
            BackgroundItem(label: "com.example.agent", kind: .launchAgent, scope: .user, path: "/b"),
            BackgroundItem(label: "com.apple.mail.helper", kind: .loginItem, scope: .insideApp, path: "/c"),
        ]
        #expect(SpeedReport.shown(items).map(\.path) == ["/b", "/c"])
        // What the never-touch list keeps is marked, so it's never offered for removing.
        let guarded = BackgroundItem(label: "com.pugglesoft.GuardDog.HelperAgent", kind: .launchAgent, scope: .everyone,
                                     path: "/Library/LaunchAgents/com.pugglesoft.GuardDog.HelperAgent.plist")
        let marked = SpeedReport.shown(items + [guarded], neverTouch: NeverTouch(home: "/Users/pug"))
        #expect(marked.map { $0.isProtected == true } == [false, false, true])
        let tasks = SpeedReport.tasks(MaintenanceCheck(spotlightSearches: [4, 5], vpnConnected: true))
        #expect(tasks.map(\.task) == MaintenanceTask.allCases)
        #expect(tasks.filter(\.suggested).map(\.task) == [.reindexSpotlight])
        #expect(tasks.first { $0.task == .flushDNS }?.notes.isEmpty == false)
    }
}
