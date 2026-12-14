import Foundation

/// Removes what the person chose from a tool's scan. Each item is checked against its rule once more, its app has to
/// be closed, and the clean-up is written to the Activity ledger before anything is removed.
public struct RuleCleaner: Sendable {
    public var scanner: RuleScanner
    public var remover: Remover
    /// Removes what needs an administrator, all at once, after macOS has asked for a password: nil where TidyPaws can't
    /// ask, and then it's left. It throws `AdminRefusal` when the person cancels.
    public var admin: (@Sendable (AdminOrder) throws -> Remover.Outcome)?

    public init(scanner: RuleScanner, remover: Remover,
                admin: (@Sendable (AdminOrder) throws -> Remover.Outcome)? = nil) {
        self.scanner = scanner
        self.remover = remover
        self.admin = admin
    }

    static let unknownReason = "It wasn’t in the last scan."
    static let ruleReason = "TidyPaws’ rules no longer offer it."
    static let ignoredReason = "It’s on the Ignore List."
    static let adminReason = "It needs an administrator’s password, which this version of TidyPaws can’t ask for yet."
    static let toolGoneReason = "Its tool no longer lists it, so it was left."

    /// Removes the items with these ids from `results`. `progress` hears each item as it goes, with what's been
    /// freed or moved to the Trash so far.
    public func clean(_ results: ToolResults, chosen: [ResultItem.ID], ledger: Ledger?, now: Date = Date(),
                      progress: (String, Int64) -> Void = { _, _ in }, shouldStop: () -> Bool = { false }) throws
        -> CleanReport {
        var report = CleanReport(tools: [results.tool])
        var requests: [Remover.Request] = []
        var adminRequests: [Remover.Request] = []
        var toolItems: [(rule: Rule, cleanup: OwnCleanup, items: [ResultItem])] = []
        for id in Set(chosen).sorted() {
            guard let (group, item) = results.item(id) else {
                report.skipped.append(Skip(path: id, reason: Self.unknownReason))
                continue
            }
            guard let rule = scanner.book.rule(group.id), rule.tool == results.tool else {
                report.skipped.append(Skip(path: item.path, reason: Self.ruleReason))
                continue
            }
            if let cleanup = rule.command {
                if let reason = toolProblem(with: item, rule: rule) ?? scanner.tools.notReady(cleanup) {
                    report.skipped.append(Skip(path: item.path, reason: reason))
                } else if let index = toolItems.firstIndex(where: { $0.rule.id == rule.id }) {
                    toolItems[index].items.append(item)
                } else {
                    toolItems.append((rule, cleanup, [item]))
                }
                continue
            }
            if let reason = problem(with: item, rule: rule) {
                report.skipped.append(Skip(path: item.path, reason: reason))
                continue
            }
            let request = Remover.Request(path: item.path, scope: rule.scope, removal: rule.removal,
                                          cutoff: rule.cutoff(now: now), modified: item.modified,
                                          device: item.device, inode: item.inode)
            if rule.needsAdmin { adminRequests.append(request) } else { requests.append(request) }
        }
        guard !requests.isEmpty || !adminRequests.isEmpty || !toolItems.isEmpty else { return report }
        // Written down first, so a clean-up that's cut short still shows in Activity.
        let planned = requests.map(\.path) + adminRequests.map(\.path) + toolItems.flatMap { $0.items.map(\.path) }
        let entry = try ledger?.begin(tool: results.tool, planned: planned, at: now)
        var outcome = Remover.Outcome()
        for request in requests {
            if shouldStop() { break }
            outcome.add(remover.remove(request, shouldStop: shouldStop))
            progress(request.path, outcome.freed + outcome.trashedBytes)
        }
        if !adminRequests.isEmpty, !shouldStop(), let admin {
            // One password for all of it.
            progress(adminRequests[0].path, outcome.freed + outcome.trashedBytes)
            do {
                outcome.add(try admin(AdminOrder(home: scanner.environment.home, requests: adminRequests)))
            } catch let refusal as AdminRefusal {
                let reason = refusal.cancelled ? AdminRefusal.cancelledReason : refusal.message
                outcome.skipped += adminRequests.map { Skip(path: $0.path, reason: reason) }
            } catch {
                outcome.skipped += adminRequests.map { Skip(path: $0.path, reason: error.localizedDescription) }
            }
        }
        for (_, cleanup, items) in toolItems {
            if shouldStop() { break }
            outcome.add(runOwn(cleanup, for: items, freedBefore: outcome.freed + outcome.trashedBytes,
                               progress: progress, shouldStop: shouldStop))
        }
        report.freed = outcome.freed
        report.trashedBytes = outcome.trashedBytes
        report.removedFiles = outcome.removedFiles
        report.trashedItems = outcome.trashed.count
        report.skipped += outcome.skipped
        if let entry { try ledger?.finish(entry, report: report, trashed: outcome.trashed, at: Date()) }
        return report
    }

    /// Runs a tool's own clean-up for what was chosen. The tool is asked again first, and only what it still lists is
    /// given to its command, by what it calls it now; what that freed is what it no longer lists afterwards.
    func runOwn(_ cleanup: OwnCleanup, for items: [ResultItem], freedBefore: Int64, progress: (String, Int64) -> Void,
                shouldStop: () -> Bool) -> Remover.Outcome {
        var outcome = Remover.Outcome()
        let tools = scanner.tools
        let before = tools.find(cleanup, measuresClones: scanner.measuresClones)
        var finds: [OwnFind] = []
        for item in items {
            if let find = before.first(where: { $0.path == item.path }) {
                finds.append(find)
            } else {
                outcome.skipped.append(Skip(path: item.path, reason: Self.toolGoneReason))
            }
        }
        guard !finds.isEmpty else { return outcome }
        var ran: [OwnFind] = []
        for (find, command) in tools.commands(cleanup, for: finds) {
            if shouldStop() { break }
            progress(find.path, freedBefore + outcome.freed)
            let result = tools.runner.run(command)
            ran.append(find)
            if !result.succeeded {
                let why = result.timedOut ? "it took too long and was stopped" : (result.lastLine ?? "it gave no reason")
                outcome.skipped.append(Skip(path: find.path, reason: "“\(command.shown)” didn’t finish: \(why)."))
            }
        }
        guard !ran.isEmpty else { return outcome }
        let after = tools.find(cleanup, measuresClones: scanner.measuresClones)
        for find in ran {
            let left = after.first { $0.key == find.key && $0.path == find.path }
            outcome.freed += max(0, find.bytes - (left?.bytes ?? 0))
            outcome.removedFiles += max(0, find.files - (left?.files ?? 0))
        }
        progress(ran.last?.path ?? "", freedBefore + outcome.freed)
        return outcome
    }

    /// Why something a tool removes itself can't go now, if it can't.
    func toolProblem(with item: ResultItem, rule: Rule) -> String? {
        if scanner.settings.isIgnored(item.path) { return Self.ignoredReason }
        if rule.needsAdmin { return Self.adminReason }
        if let owner = scanner.runningOwner(of: item.name, rule: rule) { return "Quit \(owner) first, then clean again." }
        return nil
    }

    /// Why an item from the scan can't go now, if it can't: its rule must still match it, and its app be closed.
    func problem(with item: ResultItem, rule: Rule) -> String? {
        if let reason = scanner.neverTouch.reason(for: item.path) { return reason }
        let name = rule.name(of: item.path, in: scanner.environment)
        let matched = rule.paths.contains { PathPattern.matches(path: item.path, pattern: $0, in: scanner.environment) }
            || rule.search?.accepts(item.path, in: scanner.environment) == true
        guard matched, !rule.excludes(name: name), !ProtectedApps.protects(name),
              rule.condition?.holds(at: item.path) ?? true else { return Self.ruleReason }
        if scanner.settings.isIgnored(item.path) { return Self.ignoredReason }
        if rule.needsAdmin, admin == nil { return Self.adminReason }
        if let owner = scanner.runningOwner(of: name, rule: rule) { return "Quit \(owner) first, then clean again." }
        return nil
    }
}
