import Foundation
import TidyPawsKit

/// Speed: which maintenance tasks a check suggests and running them, what starts by itself and turning it off or
/// removing it, and Time Machine's snapshots. Whatever only an administrator may do goes to tidypaws-admin by name, in
/// one batch, so macOS asks for the password once.
extension HelperCore {
    static let speedTools: [Tool] = [.maintenance, .backgroundItems, .localSnapshots]
    static let speedGoneReason = "That’s no longer in Speed’s list. Look again, then choose."

    /// What starts by itself, with the apps whose own items are listed.
    nonisolated static func backgroundItems(home: String) -> BackgroundItems {
        BackgroundItems(home: home, apps: BackgroundItems.apps(in: ["/Applications", home + "/Applications"]))
    }

    private var adminTool: String { HelperDelegate.app.appendingPathComponent("Contents/Helpers/tidypaws-admin").path }

    /// Looks at what Speed offers, one part at a time.
    func lookAtSpeed() async -> HelperReply {
        guard work == nil else { return HelperReply(error: Self.busyReason) }
        let state = begin(Self.speedTools, .scanning)
        let watching = watch(state)
        let home = environment.home
        let neverTouch = neverTouch
        let runner = CommandRunner.system(environment: environment)
        let check = await Task.detached(priority: .userInitiated) {
            state.report("Timing two Spotlight searches", 0)
            return MaintenanceCheck(spotlightSearches: MaintenanceCheck.timeSpotlight(runner: runner, home: home),
                                    vpnConnected: Self.vpnIsConnected(),
                                    mailIsOpen: ProcessReader.isRunning(MaintenanceTask.mailProgram))
        }.value
        work?.tool = .backgroundItems
        let items = await Task.detached(priority: .userInitiated) {
            state.report("Looking at what starts by itself", 0)
            return SpeedReport.shown(Self.backgroundItems(home: home).inventory(runner: runner), neverTouch: neverTouch)
        }.value
        work?.tool = .localSnapshots
        let snapshots = await Task.detached(priority: .userInitiated) {
            state.report("Listing Time Machine’s snapshots", 0)
            return LocalSnapshots.list(runner: runner)
        }.value
        watching.cancel()
        let report = SpeedReport(tasks: SpeedReport.tasks(check), items: items, snapshots: snapshots, lookedAt: Date())
        speed = report
        speedAt = Date()
        end()
        return HelperReply(snapshot: snapshot, speed: report)
    }

    // MARK: Maintenance

    /// Runs the chosen tasks: the person's own first, then those that need an administrator, in one batch.
    func runMaintenance(_ tasks: [MaintenanceTask]) async -> HelperReply {
        guard work == nil else { return HelperReply(error: Self.busyReason) }
        let chosen = MaintenanceTask.allCases.filter(tasks.contains)
        guard !chosen.isEmpty else { return HelperReply(snapshot: snapshot, speed: speed) }
        let state = begin([.maintenance], .cleaning)
        let watching = watch(state)
        let environment = environment
        let ledger = ledger
        let tool = adminTool
        let result = await Task.detached(priority: .userInitiated) {
            Result { () throws -> [MaintenanceOutcome] in
                let entry = try ledger.begin(tool: .maintenance, planned: chosen.map(\.title))
                let runner = CommandRunner.system(environment: environment)
                var outcomes: [MaintenanceOutcome] = []
                for task in chosen where !task.needsAdmin {
                    state.report(task.title, 0)
                    outcomes.append(Maintenance.run(task, runner: runner, environment: environment))
                }
                let admin = chosen.filter(\.needsAdmin)
                if !admin.isEmpty {
                    state.report(admin.map(\.title).joined(separator: ", "), 0)
                    let order = AdminOrder(home: environment.home, requests: [], commands: admin.map { .maintenance($0) })
                    do {
                        let answer = try AdminBatch.answer(order, tool: tool, runner: runner,
                                                           prompt: Self.maintenancePrompt(admin))
                        for (task, ran) in zip(admin, answer.ran) {
                            outcomes.append(MaintenanceOutcome(task: task, status: ran.succeeded ? .done : .failed,
                                                               message: ran.succeeded ? Maintenance.doneMessage(task)
                                                                   : ran.message ?? "It didn’t say why."))
                        }
                    } catch {
                        outcomes += admin.map { MaintenanceOutcome(task: $0, status: .notRun,
                                                                   message: error.localizedDescription) }
                    }
                }
                outcomes.sort { chosen.firstIndex(of: $0.task) ?? 0 < chosen.firstIndex(of: $1.task) ?? 0 }
                let left = outcomes.filter { $0.status != .done }.map { Skip(path: $0.task.title, reason: $0.message) }
                try ledger.finish(entry, report: CleanReport(tools: [.maintenance], skipped: left), trashed: [])
                return outcomes
            }
        }.value
        watching.cancel()
        revision += 1
        end()
        switch result {
        case let .success(outcomes):
            // What was run is no longer suggested.
            if var report = speed {
                for outcome in outcomes where outcome.status == .done {
                    if let index = report.tasks.firstIndex(where: { $0.task == outcome.task }) {
                        report.tasks[index].suggested = false
                    }
                }
                speed = report
            }
            speedAt = Date()
            changed()
            return HelperReply(snapshot: snapshot, speed: speed, maintained: outcomes)
        case let .failure(error):
            return HelperReply(error: error.localizedDescription, snapshot: snapshot)
        }
    }

    nonisolated static func maintenancePrompt(_ tasks: [MaintenanceTask]) -> String {
        let doing = tasks.map { task in
            switch task {
            case .flushDNS: "flush your Mac’s DNS cache"
            case .reindexSpotlight: "have Spotlight build its index again"
            case .speedUpMail: "tidy Mail’s index"
            case .clearQuickLook: "clear Quick Look’s thumbnails"
            }
        }
        return "TidyPaws wants to " + doing.joined(separator: " and ") + "."
    }

    // MARK: Background items

    /// Turns off, turns on or removes what starts by itself. Each is found afresh on disk first; what starts for
    /// everyone or with the Mac goes to the admin tool, which finds it afresh again.
    func changeBackgroundItem(_ path: String, _ action: BackgroundItemAction) async -> HelperReply {
        guard work == nil else { return HelperReply(error: Self.busyReason) }
        if action == .remove, let problem = cleaningProblem { return HelperReply(error: problem) }
        guard let item = speed?.items.first(where: { $0.path == path }) else {
            return HelperReply(error: Self.speedGoneReason)
        }
        let home = environment.home
        let finder = Self.backgroundItems(home: home)
        let plan = await Task.detached(priority: .userInitiated) { finder.plan(action, forItemAt: path) }.value
        let steps: LaunchSteps
        switch plan {
        case let .steps(found): steps = found
        case .openLoginItemsSettings:
            return HelperReply(error: "It’s part of an app, so it’s turned on or off in System Settings ▸ General ▸ "
                + "Login Items & Extensions.")
        case let .unavailable(reason): return HelperReply(error: reason)
        }
        // What would go is checked before anything is stopped, so nothing is left stopped that can't then go.
        for path in steps.trash {
            if let reason = neverTouch.reason(for: path) {
                return HelperReply(error: "\((path as NSString).lastPathComponent) can’t go: \(reason)")
            }
        }
        let state = begin([.backgroundItems], .cleaning)
        let watching = watch(state)
        let environment = environment
        let ledger = ledger
        let tool = adminTool
        let remover = Remover(neverTouch: neverTouch)
        let name = item.owner?.name ?? item.label
        let result = await Task.detached(priority: .userInitiated) {
            Result { () throws -> String? in
                state.report(path, 0)
                let runner = CommandRunner.system(environment: environment)
                let entry = action == .remove ? try ledger.begin(tool: .backgroundItems, planned: steps.trash) : nil
                var report = CleanReport(tools: [.backgroundItems])
                var trashed: [TrashedItem] = []
                var problem: String?
                if steps.needsAdmin {
                    let order = AdminOrder(home: environment.home, requests: [],
                                           commands: [.backgroundItem(action, path: path)], user: UInt32(getuid()))
                    do {
                        let answer = try AdminBatch.answer(order, tool: tool, runner: runner,
                                                           prompt: Self.itemPrompt(action, name: name, scope: item.scope))
                        report.freed = answer.removed.freed
                        report.removedFiles = answer.removed.removedFiles
                        report.skipped = answer.removed.skipped
                        if let ran = answer.ran.first, !ran.succeeded { problem = ran.message }
                    } catch let refusal as AdminRefusal {
                        // Cancelling the password dialog is a choice, not a problem to report.
                        if !refusal.cancelled { problem = refusal.message }
                        report.skipped = steps.trash.map { Skip(path: $0, reason: refusal.message) }
                    }
                } else {
                    for step in steps.steps {
                        let outcome = runner.run(step.command)
                        guard outcome.succeeded || step.mayFail else {
                            problem = "\(step.command.shown) didn’t finish: \(outcome.lastLine ?? "it didn’t say why")."
                            break
                        }
                    }
                    if problem == nil {
                        for path in steps.trash {
                            let outcome = remover.remove(Remover.Request(path: path, scope: .item, removal: .trash))
                            trashed += outcome.trashed
                            report.trashedBytes += outcome.trashedBytes
                            report.trashedItems += outcome.trashed.count
                            report.skipped += outcome.skipped
                        }
                        problem = report.skipped.first.map { "It was left: \($0.reason)" }
                    }
                }
                if let entry { try ledger.finish(entry, report: report, trashed: trashed) }
                return problem
            }
        }.value
        watching.cancel()
        let items = await Task.detached(priority: .userInitiated) { [neverTouch] in
            SpeedReport.shown(finder.inventory(runner: .system(environment: environment)), neverTouch: neverTouch)
        }.value
        speed?.items = items
        speedAt = Date()
        if action == .remove { revision += 1 }
        end()
        switch result {
        case let .success(problem): return HelperReply(error: problem, snapshot: snapshot, speed: speed)
        case let .failure(error): return HelperReply(error: error.localizedDescription, snapshot: snapshot, speed: speed)
        }
    }

    nonisolated static func itemPrompt(_ action: BackgroundItemAction, name: String, scope: BackgroundItem.Scope) -> String {
        let whose = scope == .systemDaemon ? "which starts with your Mac" : "which starts for everyone who logs in"
        switch action {
        case .turnOff: return "TidyPaws wants to turn off “\(name)”, \(whose)."
        case .turnOn: return "TidyPaws wants to turn on “\(name)”, \(whose)."
        case .remove: return "TidyPaws wants to remove “\(name)”, \(whose)."
        }
    }

    // MARK: Time Machine snapshots

    /// Deletes the chosen snapshots, which only an administrator may, then lists them again.
    func deleteSnapshots(_ stamps: [String]) async -> HelperReply {
        guard work == nil else { return HelperReply(error: Self.busyReason) }
        if let problem = cleaningProblem { return HelperReply(error: problem) }
        let known = speed?.snapshots ?? []
        let chosen = known.filter { stamps.contains($0.stamp) }
        guard !chosen.isEmpty else { return HelperReply(error: Self.speedGoneReason) }
        let state = begin([.localSnapshots], .cleaning)
        let watching = watch(state)
        let environment = environment
        let ledger = ledger
        let tool = adminTool
        let result = await Task.detached(priority: .userInitiated) {
            Result { () throws -> String? in
                state.report("Deleting \(chosen.count == 1 ? "a snapshot" : "\(chosen.count) snapshots")", 0)
                let runner = CommandRunner.system(environment: environment)
                let entry = try ledger.begin(tool: .localSnapshots, planned: chosen.map(\.name))
                let order = AdminOrder(home: environment.home, requests: [],
                                       commands: chosen.map { .deleteSnapshot($0.stamp) })
                var report = CleanReport(tools: [.localSnapshots])
                var problem: String?
                do {
                    let count = chosen.count == 1 ? "a Time Machine snapshot" : "\(chosen.count) Time Machine snapshots"
                    let answer = try AdminBatch.answer(order, tool: tool, runner: runner,
                                                       prompt: "TidyPaws wants to delete \(count) kept on this Mac.")
                    for (snapshot, ran) in zip(chosen, answer.ran) where !ran.succeeded {
                        report.skipped.append(Skip(path: snapshot.name, reason: ran.message ?? "It didn’t say why."))
                    }
                    problem = report.skipped.first.map { "Not every snapshot was deleted: \($0.reason)" }
                } catch let refusal as AdminRefusal {
                    if !refusal.cancelled { problem = refusal.message }
                    report.skipped = chosen.map { Skip(path: $0.name, reason: refusal.message) }
                }
                try ledger.finish(entry, report: report, trashed: [])
                return problem
            }
        }.value
        watching.cancel()
        let snapshots = await Task.detached(priority: .userInitiated) {
            LocalSnapshots.list(runner: .system(environment: environment))
        }.value
        speed?.snapshots = snapshots
        speedAt = Date()
        revision += 1
        end()
        switch result {
        case let .success(problem): return HelperReply(error: problem, snapshot: snapshot, speed: speed)
        case let .failure(error): return HelperReply(error: error.localizedDescription, snapshot: snapshot, speed: speed)
        }
    }

    // MARK: Checks

    /// Whether a VPN is connected: a tunnel interface that's up with an IPv4 address. macOS keeps tunnels of its own
    /// with only IPv6 link-local addresses, which aren't counted.
    nonisolated static func vpnIsConnected() -> Bool {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return false }
        defer { freeifaddrs(list) }
        var found = false
        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let entry = pointer.pointee
            let name = String(cString: entry.ifa_name)
            guard ["utun", "ipsec", "ppp", "tun", "wg"].contains(where: name.hasPrefix),
                  entry.ifa_flags & UInt32(IFF_UP) != 0, entry.ifa_flags & UInt32(IFF_RUNNING) != 0,
                  let address = entry.ifa_addr, address.pointee.sa_family == UInt8(AF_INET) else { continue }
            found = true
        }
        return found
    }
}
