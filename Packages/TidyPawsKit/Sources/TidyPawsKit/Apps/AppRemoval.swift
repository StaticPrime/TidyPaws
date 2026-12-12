import Foundation

/// Uninstalls an app with what the person chose of its files, or resets it: removes its files and keeps the app.
/// Everything goes to the Trash, from where Activity can put it back, except what only an administrator may remove,
/// which the admin tool deletes after macOS has asked for a password once.
public struct AppRemoval: Sendable {
    public var finder: AppFileFinder
    public var remover: Remover
    /// Removes what needs an administrator, all at once: nil where TidyPaws can't ask, and then it's left.
    public var admin: (@Sendable (AdminOrder) throws -> Remover.Outcome)?
    /// Stops the app's launch agents and resets what macOS let it do.
    public var runner: CommandRunner
    public var measuresClones: Bool

    public init(finder: AppFileFinder, remover: Remover, admin: (@Sendable (AdminOrder) throws -> Remover.Outcome)? = nil,
                runner: CommandRunner = .none, measuresClones: Bool = true) {
        self.finder = finder
        self.remover = remover
        self.admin = admin
        self.runner = runner
        self.measuresClones = measuresClones
    }

    static let goneReason = "TidyPaws no longer finds it with the app, so it was left."
    static let appStayedReason = "The app itself couldn’t be moved to the Trash, so this was left with it."
    static let adminReason = "It needs an administrator’s password, which TidyPaws couldn’t ask for."
    static let receiptStaysReason = "The app stays when it’s reset, so the receipt for what installed it does too."

    /// An app's files, measured and grouped as the review shows them. What only an administrator may remove has
    /// groups of its own, as it's deleted rather than moved to the Trash.
    public func results(for app: AppBundle, files: [AppFile], now: Date = Date()) -> ToolResults {
        var groups: [String: ResultGroup] = [:]
        var order: [String] = []
        for file in files {
            if file.kind == .receipts {
                if groups[file.kind.rawValue] == nil {
                    order.append(file.kind.rawValue)
                    groups[file.kind.rawValue] = ResultGroup(id: file.kind.rawValue, title: file.kind.title,
                                                             description: file.kind.description, removal: .delete,
                                                             needsAdmin: true, items: [], symbol: file.kind.symbol)
                }
                groups[file.kind.rawValue]?.items.append(Self.receiptItem(file.path, app: app))
                continue
            }
            guard let top = Walker.Item.at(file.path) else { continue }
            var tally = SpaceTally()
            Walker().walk(file.path) { item in
                if item.kind != .folder { measuresClones ? tally.addMeasuring(item) : tally.add(item) }
                return .goOn
            }
            let admin = file.kind != .app && Self.needsAdmin(file.path, folder: top.kind == .folder)
            let id = file.kind.rawValue + (admin ? "-everyone" : "")
            if groups[id] == nil {
                order.append(id)
                groups[id] = ResultGroup(id: id, title: file.kind.title + (admin ? " for Every Account" : ""),
                                         description: file.kind.description
                                             + (admin ? " They’re kept for everyone who uses this Mac, so they’re deleted, after macOS asks for an administrator’s password." : ""),
                                         removal: admin ? .delete : .trash, needsAdmin: admin, items: [],
                                         symbol: file.kind.symbol)
            }
            let name = file.kind == .app ? app.title : (file.path as NSString).lastPathComponent
            groups[id]?.items.append(ResultItem(id: file.path, path: file.path, name: name, bytes: tally.bytes,
                                                files: tally.files, modified: tally.newest, selected: file.sure,
                                                app: app.bundleID, device: top.device, inode: top.inode,
                                                note: file.note,
                                                allocated: tally.allocated > tally.bytes ? tally.allocated : nil))
        }
        return ToolResults(tool: .uninstaller, scannedAt: now, groups: order.compactMap { groups[$0] })
    }

    /// A package's receipt as the review shows it: named by the package, with what its two files take.
    static func receiptItem(_ path: String, app: AppBundle) -> ResultItem {
        let id = String((path as NSString).lastPathComponent.dropLast(".plist".count))
        let folder = (path as NSString).deletingLastPathComponent
        let sizes = PackageReceipts.paths(of: id, folder: folder).compactMap { Walker.Item.at($0) }
        let version = PackageReceipts.receipt(id, folder: folder)?.version
        return ResultItem(id: path, path: path, name: id, bytes: sizes.reduce(0) { $0 + $1.allocated }, files: sizes.count,
                          modified: sizes.map(\.modified).max(), selected: false, app: app.bundleID,
                          device: sizes.first?.device ?? 0, inode: sizes.first?.inode ?? 0,
                          note: version.map { "The receipt for version \($0) of the installer." })
    }

    /// Whether only an administrator may move what's at `path`: its folder isn't the person's to change, or, for a
    /// folder, the folder itself isn't.
    static func needsAdmin(_ path: String, folder: Bool) -> Bool {
        access((path as NSString).deletingLastPathComponent, W_OK) != 0 || (folder && access(path, W_OK) != 0)
    }

    /// Removes what was chosen from `found`, by item id, once the finder still finds each with the app. With `keepApp`,
    /// the app itself stays: a reset. The app goes first, and nothing else does if it can't.
    public func remove(_ app: AppBundle, signing: AppBundle.Signing, cask: String?, claims: AppClaims,
                       found: ToolResults, chosen: [String], keepApp: Bool, isRunning: (String) -> Bool,
                       ledger: Ledger?, now: Date = Date(),
                       progress: (String, Int64) -> Void = { _, _ in }) throws -> CleanReport {
        var report = CleanReport(tools: [.uninstaller])
        let current = Dictionary(finder.files(of: app, signing: signing, cask: cask, claims: claims).map { ($0.path, $0) },
                                 uniquingKeysWith: { first, _ in first })
        var appRequest: Remover.Request?
        var requests: [Remover.Request] = []
        var adminRequests: [Remover.Request] = []
        var agents: [String] = []
        var daemons: [String] = []
        var forget: [(id: String, item: ResultItem)] = []
        for id in Set(chosen).sorted() {
            guard let (group, item) = found.item(id) else {
                report.skipped.append(Skip(path: id, reason: RuleCleaner.unknownReason))
                continue
            }
            guard let file = current[item.path] else {
                report.skipped.append(Skip(path: item.path, reason: Self.goneReason))
                continue
            }
            if file.kind == .receipts {
                if keepApp {
                    report.skipped.append(Skip(path: item.path, reason: Self.receiptStaysReason))
                } else {
                    forget.append((String((item.path as NSString).lastPathComponent.dropLast(".plist".count)), item))
                }
                continue
            }
            if file.kind == .app {
                if !keepApp { appRequest = Remover.Request(path: item.path, scope: .item, removal: .trash,
                                                           device: item.device, inode: item.inode) }
                continue
            }
            let admin = group.needsAdmin
            let request = Remover.Request(path: item.path, scope: .item, removal: admin ? .delete : .trash,
                                          device: item.device, inode: item.inode)
            if admin { adminRequests.append(request) } else { requests.append(request) }
            if file.kind == .loginItems, item.path.hasSuffix(".plist") {
                if item.path.contains("/LaunchDaemons/") { daemons.append(item.path) } else { agents.append(item.path) }
            }
        }
        if let open = app.allIDs.first(where: isRunning) {
            let paths = [appRequest?.path].compactMap { $0 } + requests.map(\.path) + adminRequests.map(\.path)
                + forget.map(\.item.path)
            report.skipped += paths.map { Skip(path: $0, reason: "Quit \(open == app.bundleID ? app.title : open) first, then try again.") }
            return report
        }
        let planned = [appRequest?.path].compactMap { $0 } + requests.map(\.path) + adminRequests.map(\.path)
            + forget.map(\.item.path)
        guard !planned.isEmpty else { return report }
        let entry = try ledger?.begin(tool: .uninstaller, planned: planned, at: now)
        var outcome = Remover.Outcome()
        func finish() throws -> CleanReport {
            report.freed = outcome.freed
            report.trashedBytes = outcome.trashedBytes
            report.removedFiles = outcome.removedFiles
            report.trashedItems = outcome.trashed.count
            report.skipped += outcome.skipped
            if let entry { try ledger?.finish(entry, report: report, trashed: outcome.trashed, at: Date()) }
            return report
        }

        if let appRequest {
            progress(appRequest.path, 0)
            let moved = remover.remove(appRequest)
            outcome.add(moved)
            if moved.trashed.isEmpty {
                outcome.skipped += ((requests + adminRequests).map(\.path) + forget.map(\.item.path))
                    .map { Skip(path: $0, reason: Self.appStayedReason) }
                return try finish()
            }
        }
        // Launch agents stop before their files go, so nothing they started keeps running from the Trash.
        for agent in agents {
            _ = runner.run(ToolCommand(program: "/bin/launchctl", arguments: ["bootout", "gui/\(finder.environment.user)", agent],
                                       timeout: 30))
        }
        for request in requests {
            progress(request.path, outcome.freed + outcome.trashedBytes)
            outcome.add(remover.remove(request))
        }
        if !adminRequests.isEmpty || !forget.isEmpty {
            // Receipts are forgotten in the same batch, after the app has gone, so macOS asks for a password once.
            let asked = adminRequests.map(\.path) + forget.map(\.item.path)
            if let admin {
                progress(asked[0], outcome.freed + outcome.trashedBytes)
                do {
                    let done = try admin(AdminOrder(home: finder.environment.home, requests: adminRequests, stops: daemons,
                                                    commands: forget.map { .forgetPackage($0.id) }))
                    outcome.add(done)
                    let kept = Set(done.skipped.map(\.path))
                    for (_, item) in forget where !kept.contains(item.path) {
                        outcome.freed += item.bytes
                        outcome.removedFiles += item.files
                    }
                } catch let refusal as AdminRefusal {
                    let reason = refusal.cancelled ? AdminRefusal.cancelledReason : refusal.message
                    outcome.skipped += asked.map { Skip(path: $0, reason: reason) }
                } catch {
                    outcome.skipped += asked.map { Skip(path: $0, reason: error.localizedDescription) }
                }
            } else {
                outcome.skipped += asked.map { Skip(path: $0, reason: Self.adminReason) }
            }
        }
        // What macOS let the app do (its camera, its files, its automation) is forgotten with it, or with its reset.
        if !outcome.trashed.isEmpty || outcome.removedFiles > 0 {
            _ = runner.run(ToolCommand(program: "/usr/bin/tccutil", arguments: ["reset", "All", app.bundleID], timeout: 30))
        }
        progress("", outcome.freed + outcome.trashedBytes)
        return try finish()
    }
}
