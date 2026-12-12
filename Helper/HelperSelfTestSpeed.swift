#if DEBUG
import Foundation
import TidyPawsKit

extension HelperSelfTest {
    /// Looks at what Speed offers, as the window's Look does: what launchctl has turned off must be the same afterwards,
    /// every plan must be launchctl's own, and an app's own items must only ever be sent to System Settings.
    static func speed(environment: PathEnvironment, neverTouch: NeverTouch) -> Bool {
        var ok = true
        let runner = CommandRunner.system(environment: environment)
        let finder = HelperCore.backgroundItems(home: environment.home)
        let disabled = finder.disabledCommands
        let before = [runner.run(disabled.user).output, runner.run(disabled.system).output]

        var start = Date()
        let searches = MaintenanceCheck.timeSpotlight(runner: runner, home: environment.home)
        let check = MaintenanceCheck(spotlightSearches: searches, vpnConnected: HelperCore.vpnIsConnected(),
                                     mailIsOpen: ProcessReader.isRunning(MaintenanceTask.mailProgram))
        let tasks = SpeedReport.tasks(check)
        print("\nMaintenance: Spotlight searches took \(searches.map { String(format: "%.2f s", $0) }.joined(separator: ", ")), "
            + "VPN \(check.vpnConnected ? "connected" : "not connected"), Mail \(check.mailIsOpen ? "open" : "not open"), "
            + "in \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
        for status in tasks {
            let commands = status.task.commands(environment: environment)
            print("  \(status.task.title)\(status.suggested ? " (suggested)" : ""): "
                + (commands.isEmpty ? "nothing to run" : commands.map(\.shown).joined(separator: "; ")))
            for command in commands where !["/usr/bin/dscacheutil", "/usr/bin/killall", "/usr/bin/mdutil", "/usr/bin/sqlite3",
                                            "/usr/bin/qlmanage"].contains(command.program) {
                print("  FAILED: \(status.task.title) would run \(command.program)")
                ok = false
            }
        }

        start = Date()
        let items = SpeedReport.shown(finder.inventory(runner: runner), neverTouch: neverTouch)
        print("\nLogin & Background Items: \(items.count) in \(String(format: "%.1f", Date().timeIntervalSince(start))) s")
        for scope in BackgroundItem.Scope.allCases {
            let these = items.filter { $0.scope == scope }
            guard !these.isEmpty else { continue }
            print("  \(scope.title): \(these.count)")
            for item in these.prefix(12) {
                let marks = [item.isDisabled == true ? "off" : nil, item.programExists == false ? "program gone" : nil,
                             item.isProtected == true ? "protected" : nil,
                             item.kind == .helperTool ? "nothing starts it" : nil].compactMap(\.self)
                print("    \(item.owner?.name ?? item.label)  [\(item.label)]" + (marks.isEmpty ? "" : " (\(marks.joined(separator: ", ")))"))
            }
            for item in these {
                for action in BackgroundItemAction.allCases {
                    switch finder.plan(action, for: item) {
                    case let .steps(steps):
                        if item.scope == .insideApp || steps.commands.contains(where: { $0.program != "/bin/launchctl" }) {
                            print("  FAILED: \(action.title) of \(item.label) would run \(steps.commands.map(\.shown))")
                            ok = false
                        }
                        if steps.needsAdmin != (item.scope != .user) {
                            print("  FAILED: \(action.title) of \(item.label) asks for an administrator wrongly")
                            ok = false
                        }
                        for path in steps.trash where path != item.path && path != item.helperTool {
                            print("  FAILED: removing \(item.label) would take \(path) too")
                            ok = false
                        }
                    case .openLoginItemsSettings:
                        if item.scope != .insideApp {
                            print("  FAILED: \(item.label) is sent to System Settings, but TidyPaws could change it")
                            ok = false
                        }
                    case .unavailable:
                        break
                    }
                }
            }
        }

        let snapshots = LocalSnapshots.list(runner: runner)
        print("\nTime Machine Snapshots: " + (snapshots.map { $0.isEmpty ? "none on this Mac" : "\($0.count), the newest "
            + ($0.last.map { $0.date.formatted() } ?? "")} ?? "couldn’t be listed"))

        var reader = ProcessReader()
        _ = reader.read()
        Thread.sleep(forTimeInterval: 1)
        let heavy = HeavyApp.group(reader.read(), leaving: [HelperDelegate.app.path])
        print("\nHeavy Apps: \(heavy.count) open")
        for app in heavy.prefix(6) {
            print("  \(Sizes.text(Int64(app.memory)))  \(app.cpu.map { "\(Int(($0 * 100).rounded()))%" } ?? "–")  \(app.name)"
                + (app.pids.count > 1 ? " with \(app.pids.count - 1) helpers" : ""))
        }

        let after = [runner.run(disabled.user).output, runner.run(disabled.system).output]
        if after != before {
            print("  FAILED: what launchctl has turned off changed while Speed looked")
            ok = false
        }
        return ok
    }
}
#endif
