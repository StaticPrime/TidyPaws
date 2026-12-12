import Foundation

/// Removes what was chosen of a Leftovers scan: each thing an app left behind once it's checked again that it's still
/// left over, and each installer once it's checked again that it's the same file. Everything goes to the Trash, from
/// where Activity can put it back, except what's kept for every account, which the admin tool deletes after macOS has
/// asked for a password once, stopping the launch daemons among it first.
public struct LeftoverRemoval: Sendable {
    public var finder: LeftoverFinder
    public var remover: Remover
    /// Removes what needs an administrator, all at once: nil where TidyPaws can't ask, and then it's left.
    public var admin: (@Sendable (AdminOrder) throws -> Remover.Outcome)?

    public init(finder: LeftoverFinder, remover: Remover, admin: (@Sendable (AdminOrder) throws -> Remover.Outcome)? = nil) {
        self.finder = finder
        self.remover = remover
        self.admin = admin
    }

    /// The group of installers in a Leftovers scan.
    public static let installersID = "installers"

    static let noLongerReason = "An app on this Mac uses it now, so it was left."

    /// Installers for apps that are installed already, from Downloads scans, as Leftovers offers them.
    public static func installers(_ scans: [DownloadsScan]) -> ResultGroup? {
        let items = scans.flatMap(\.items).filter { $0.group == .installers }.map { item in
            ResultItem(id: item.path, path: item.path, name: (item.path as NSString).lastPathComponent, bytes: item.frees,
                       files: item.files, modified: item.modified, selected: true, device: item.device, inode: item.inode,
                       lastUsed: item.lastOpened,
                       note: item.relatedTo.map { "\(($0 as NSString).lastPathComponent.replacingOccurrences(of: ".app", with: "")) is installed already." },
                       allocated: item.allocated > item.frees ? item.allocated : nil)
        }
        guard !items.isEmpty else { return nil }
        return ResultGroup(id: installersID, title: "Installers",
                           description: "Disk images, packages and archives you downloaded to install apps that are on this Mac now. Once an app is installed, its installer isn’t needed: the app updates itself or you can download it again. They go to the Trash.",
                           removal: .trash, needsAdmin: false, items: items.sorted { $0.bytes > $1.bytes },
                           symbol: "shippingbox.and.arrow.backward.fill")
    }

    public func remove(_ found: ToolResults, chosen: [String], installed: InstalledClaims, ledger: Ledger?,
                       now: Date = Date(), progress: (String, Int64) -> Void = { _, _ in },
                       shouldStop: () -> Bool = { false }) throws -> CleanReport {
        var report = CleanReport(tools: [.leftovers])
        var requests: [Remover.Request] = []
        var adminRequests: [Remover.Request] = []
        var daemons: [String] = []
        for id in Set(chosen).sorted() {
            guard let (group, item) = found.item(id) else {
                report.skipped.append(Skip(path: id, reason: RuleCleaner.unknownReason))
                continue
            }
            if group.id != Self.installersID,
               !finder.stillLeftOver(item.path, installed: installed, goneApp: group.id.hasPrefix(LeftoverFinder.goneGroup)) {
                report.skipped.append(Skip(path: item.path, reason: Self.noLongerReason))
                continue
            }
            let request = Remover.Request(path: item.path, scope: .item, removal: group.needsAdmin ? .delete : .trash,
                                          modified: group.needsAdmin ? nil : item.modified, device: item.device,
                                          inode: item.inode)
            if group.needsAdmin {
                adminRequests.append(request)
                if item.path.hasPrefix(finder.system + "/Library/LaunchDaemons/") { daemons.append(item.path) }
            } else {
                requests.append(request)
            }
        }
        let planned = requests.map(\.path) + adminRequests.map(\.path)
        guard !planned.isEmpty else { return report }
        let entry = try ledger?.begin(tool: .leftovers, planned: planned, at: now)
        var outcome = Remover.Outcome()
        for request in requests {
            if shouldStop() { break }
            progress(request.path, outcome.freed + outcome.trashedBytes)
            outcome.add(remover.remove(request))
        }
        if !adminRequests.isEmpty, !shouldStop() {
            if let admin {
                progress(adminRequests[0].path, outcome.freed + outcome.trashedBytes)
                do {
                    outcome.add(try admin(AdminOrder(home: finder.environment.home, requests: adminRequests, stops: daemons)))
                } catch let refusal as AdminRefusal {
                    let reason = refusal.cancelled ? AdminRefusal.cancelledReason : refusal.message
                    outcome.skipped += adminRequests.map { Skip(path: $0.path, reason: reason) }
                } catch {
                    outcome.skipped += adminRequests.map { Skip(path: $0.path, reason: error.localizedDescription) }
                }
            } else {
                outcome.skipped += adminRequests.map { Skip(path: $0.path, reason: AppRemoval.adminReason) }
            }
        }
        progress("", outcome.freed + outcome.trashedBytes)
        report.freed = outcome.freed
        report.trashedBytes = outcome.trashedBytes
        report.removedFiles = outcome.removedFiles
        report.trashedItems = outcome.trashed.count
        report.skipped += outcome.skipped
        if let entry { try ledger?.finish(entry, report: report, trashed: outcome.trashed, at: Date()) }
        return report
    }
}
